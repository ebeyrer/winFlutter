import ARKit
import Flutter
import MetalKit
import UIKit

/// The ARKit clown lens: a live face filter like a camera app lens.
///
/// ARKit tracks a 3D face mesh (1,220 points) at 60 fps with the TrueDepth
/// camera. Metal draws each frame:
/// 1. The camera image.
/// 2. The face mesh with the camera image on it. The mesh points move (big
///    eyes, wide mouth), so the real face changes shape.
/// 3. Clown paint on the face mesh. The paint uses the light of the real skin,
///    so it looks painted on.
/// 4. 3D spheres: a red nose that grows when the mouth opens, and a wig.
///
/// Channel `wintheyear/clown_lens`:
/// - `isSupported` -> Bool. False if the device has no TrueDepth camera.
/// - `capture` -> PNG bytes of the next frame, as the user sees it.
/// - To Dart: `onFace` {found: Bool}, `onError` {message: String}.
///
/// Platform view: `wintheyear/clown_lens_view`.
final class ClownLensPlugin: NSObject, FlutterPlugin {
  static let channelName = "wintheyear/clown_lens"
  static let viewType = "wintheyear/clown_lens_view"

  private static var channel: FlutterMethodChannel?
  static weak var activeView: ClownLensView?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = ClownLensPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    Self.channel = channel
    registrar.register(ClownLensViewFactory(), withId: viewType)
  }

  static var isSupported: Bool {
    ARFaceTrackingConfiguration.isSupported && MTLCreateSystemDefaultDevice() != nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(Self.isSupported)
    case "capture":
      guard let view = Self.activeView else {
        result(FlutterError(code: "no_view", message: "The clown lens is not on screen.", details: nil))
        return
      }
      view.capturePNG { data in
        if let data = data {
          result(FlutterStandardTypedData(bytes: data))
        } else {
          result(FlutterError(code: "capture_failed", message: "Could not take the photo.", details: nil))
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func send(_ method: String, _ arguments: Any?) {
    channel?.invokeMethod(method, arguments: arguments)
  }
}

final class ClownLensViewFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    ClownLensPlatformView(frame: frame)
  }
}

final class ClownLensPlatformView: NSObject, FlutterPlatformView {
  private let content: UIView

  init(frame: CGRect) {
    if let lens = ClownLensView.make(frame: frame) {
      content = lens
      ClownLensPlugin.activeView = lens
    } else {
      content = UIView(frame: frame)
      content.backgroundColor = .black
      ClownLensPlugin.send("onError", ["message": "This phone does not support the clown lens."])
    }
    super.init()
  }

  func view() -> UIView { content }
}

/// The Metal view of the lens. It runs the AR session while it is in a window.
final class ClownLensView: MTKView {
  private let renderer: ClownLensRenderer

  /// Returns nil if the device cannot run the lens.
  static func make(frame: CGRect) -> ClownLensView? {
    guard ClownLensPlugin.isSupported,
      let device = MTLCreateSystemDefaultDevice(),
      let renderer = ClownLensRenderer(device: device)
    else { return nil }
    return ClownLensView(frame: frame, device: device, renderer: renderer)
  }

  private init(frame: CGRect, device: MTLDevice, renderer: ClownLensRenderer) {
    self.renderer = renderer
    super.init(frame: frame, device: device)
    colorPixelFormat = ClownLensRenderer.colorFormat
    depthStencilPixelFormat = ClownLensRenderer.depthFormat
    clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    clearDepth = 1
    // The capture copies the drawable texture.
    framebufferOnly = false
    preferredFramesPerSecond = 60
    delegate = renderer
  }

  required init(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      renderer.pause()
    } else {
      renderer.run()
    }
  }

  func capturePNG(_ done: @escaping (Data?) -> Void) {
    renderer.requestCapture(done)
  }
}

// MARK: - Renderer

private struct BgVertex {
  var ndc: SIMD2<Float>
  var uv: SIMD2<Float>
}

private struct FaceVertex {
  var clip: SIMD4<Float>
  var uv: SIMD2<Float>
  /// x: edge weight, y: hole.
  var extra: SIMD2<Float>
  var local: SIMD4<Float>
}

private struct FaceUniforms {
  var eyeA: SIMD4<Float>
  var eyeB: SIMD4<Float>
  /// w: the half width of the mouth.
  var mouth: SIMD4<Float>
  /// x: time, y: brightness, z: eye paint scale.
  var params: SIMD4<Float>
}

private struct SphereInstance {
  /// xyz: the center in world units, w: the radius.
  var centerRadius: SIMD4<Float>
  /// rgb: the color, w: the frizz amount (0 for a smooth ball).
  var color: SIMD4<Float>
}

private struct SphereUniforms {
  var viewProjection: simd_float4x4
  var view: simd_float4x4
  /// x: brightness.
  var params: SIMD4<Float>
}

final class ClownLensRenderer: NSObject, MTKViewDelegate, ARSessionDelegate {
  static let colorFormat = MTLPixelFormat.bgra8Unorm
  static let depthFormat = MTLPixelFormat.depth32Float

  private let device: MTLDevice
  private let queue: MTLCommandQueue
  private let session = ARSession()
  private let bgPipeline: MTLRenderPipelineState
  private let facePipeline: MTLRenderPipelineState
  private let spherePipeline: MTLRenderPipelineState
  private let noDepth: MTLDepthStencilState
  private let depth: MTLDepthStencilState
  private var textureCache: CVMetalTextureCache?

  private let sphereVertices: MTLBuffer
  private let sphereIndices: MTLBuffer
  private let sphereIndexCount: Int

  private var topology: ClownFaceTopology?
  private var faceIndices: MTLBuffer?
  private var warp = ClownWarp()

  private var pendingCapture: ((Data?) -> Void)?
  private var faceFound: Bool?
  private let startTime = CACurrentMediaTime()
  private var running = false

  init?(device: MTLDevice) {
    guard let queue = device.makeCommandQueue(),
      let library = try? device.makeLibrary(source: ClownLensShaders.source, options: nil)
    else { return nil }
    self.device = device
    self.queue = queue

    func pipeline(_ vertex: String, _ fragment: String, blend: Bool) -> MTLRenderPipelineState? {
      let d = MTLRenderPipelineDescriptor()
      d.vertexFunction = library.makeFunction(name: vertex)
      d.fragmentFunction = library.makeFunction(name: fragment)
      d.colorAttachments[0].pixelFormat = Self.colorFormat
      d.depthAttachmentPixelFormat = Self.depthFormat
      if blend {
        d.colorAttachments[0].isBlendingEnabled = true
        d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
      }
      return try? device.makeRenderPipelineState(descriptor: d)
    }
    guard let bg = pipeline("bgVertex", "bgFragment", blend: false),
      let face = pipeline("faceVertex", "faceFragment", blend: false),
      let sphere = pipeline("sphereVertex", "sphereFragment", blend: false)
    else { return nil }
    bgPipeline = bg
    facePipeline = face
    spherePipeline = sphere

    let off = MTLDepthStencilDescriptor()
    off.depthCompareFunction = .always
    off.isDepthWriteEnabled = false
    let on = MTLDepthStencilDescriptor()
    on.depthCompareFunction = .less
    on.isDepthWriteEnabled = true
    guard let offState = device.makeDepthStencilState(descriptor: off),
      let onState = device.makeDepthStencilState(descriptor: on)
    else { return nil }
    noDepth = offState
    depth = onState

    // A unit sphere. The position is also the normal.
    var unit: [SIMD4<Float>] = []
    var idx: [UInt16] = []
    let lat = 18
    let lon = 28
    for i in 0...lat {
      let theta = Float(i) / Float(lat) * .pi
      for j in 0...lon {
        let phi = Float(j) / Float(lon) * 2 * .pi
        unit.append([sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi), 1])
      }
    }
    for i in 0..<lat {
      for j in 0..<lon {
        let a = UInt16(i * (lon + 1) + j)
        let b = a + 1
        let c = a + UInt16(lon + 1)
        let d = c + 1
        idx += [a, c, b, b, c, d]
      }
    }
    guard
      let sv = device.makeBuffer(
        bytes: unit, length: unit.count * MemoryLayout<SIMD4<Float>>.stride),
      let si = device.makeBuffer(bytes: idx, length: idx.count * MemoryLayout<UInt16>.stride)
    else { return nil }
    sphereVertices = sv
    sphereIndices = si
    sphereIndexCount = idx.count

    super.init()
    CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)
    session.delegate = self
  }

  func run() {
    guard !running else { return }
    running = true
    let config = ARFaceTrackingConfiguration()
    config.maximumNumberOfTrackedFaces = 1
    config.isLightEstimationEnabled = true
    session.run(config, options: [.resetTracking, .removeExistingAnchors])
  }

  func pause() {
    guard running else { return }
    running = false
    session.pause()
    if let done = pendingCapture {
      pendingCapture = nil
      done(nil)
    }
  }

  func requestCapture(_ done: @escaping (Data?) -> Void) {
    if let old = pendingCapture { old(nil) }
    pendingCapture = done
  }

  // MARK: ARSessionDelegate

  func session(_ session: ARSession, didFailWithError error: Error) {
    let message = (error as NSError).localizedDescription
    DispatchQueue.main.async {
      ClownLensPlugin.send("onError", ["message": message])
    }
  }

  // MARK: MTKViewDelegate

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  func draw(in view: MTKView) {
    let size = view.drawableSize
    guard running, size.width > 0, size.height > 0,
      let frame = session.currentFrame,
      let cache = textureCache,
      let pass = view.currentRenderPassDescriptor,
      let drawable = view.currentDrawable,
      let cmd = queue.makeCommandBuffer()
    else { return }

    let pixels = frame.capturedImage
    guard let yRef = Self.texture(pixels, plane: 0, format: .r8Unorm, cache: cache),
      let cRef = Self.texture(pixels, plane: 1, format: .rg8Unorm, cache: cache),
      let yTex = CVMetalTextureGetTexture(yRef),
      let cTex = CVMetalTextureGetTexture(cRef),
      let enc = cmd.makeRenderCommandEncoder(descriptor: pass)
    else { return }
    enc.setCullMode(.none)

    // Normalized view point -> camera image point.
    let toCamera = frame.displayTransform(for: .portrait, viewportSize: size).inverted()
    func imageUV(_ vx: Float, _ vy: Float) -> SIMD2<Float> {
      let p = CGPoint(x: CGFloat(vx), y: CGFloat(vy)).applying(toCamera)
      return [Float(p.x), Float(p.y)]
    }

    // 1. The camera image. The front camera view is a mirror image: the
    // screen x of a camera point is flipped.
    let corners: [SIMD2<Float>] = [[-1, -1], [1, -1], [-1, 1], [1, 1]]
    let bg = corners.map { c in
      BgVertex(ndc: c, uv: imageUV((1 - c.x) / 2, (1 - c.y) / 2))
    }
    enc.setRenderPipelineState(bgPipeline)
    enc.setDepthStencilState(noDepth)
    enc.setVertexBytes(bg, length: bg.count * MemoryLayout<BgVertex>.stride, index: 0)
    enc.setFragmentTexture(yTex, index: 0)
    enc.setFragmentTexture(cTex, index: 1)
    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

    let brightness = Float(
      min(max((frame.lightEstimate?.ambientIntensity ?? 1000) / 1000, 0.7), 1.25))

    let anchor = frame.anchors.compactMap { $0 as? ARFaceAnchor }.first
    let found = anchor?.isTracked ?? false
    if found != faceFound {
      faceFound = found
      ClownLensPlugin.send("onFace", ["found": found])
    }

    if let anchor = anchor, found {
      drawFace(
        anchor: anchor, frame: frame, size: size, encoder: enc, imageUV: imageUV,
        brightness: brightness)
    }
    enc.endEncoding()

    if let done = pendingCapture {
      pendingCapture = nil
      capture(drawable.texture, commandBuffer: cmd, done: done)
    }

    cmd.present(drawable)
    cmd.addCompletedHandler { _ in
      // Keep the camera textures until the GPU is done with them.
      _ = yRef
      _ = cRef
    }
    cmd.commit()
  }

  private func drawFace(
    anchor: ARFaceAnchor, frame: ARFrame, size: CGSize, encoder enc: MTLRenderCommandEncoder,
    imageUV: (Float, Float) -> SIMD2<Float>, brightness: Float
  ) {
    let geometry = anchor.geometry
    let vertices = geometry.vertices
    if topology == nil || topology?.meshVertexCount != vertices.count {
      let triangles = geometry.triangleIndices.map { Int($0) }
      topology = ClownFaceTopology(vertices: vertices, triangles: triangles)
      if let t = topology {
        faceIndices = device.makeBuffer(
          bytes: t.indices, length: t.indices.count * MemoryLayout<UInt16>.stride)
      }
    }
    guard let t = topology, let indexBuffer = faceIndices else { return }

    let camera = frame.camera
    let projection = camera.projectionMatrix(
      for: .portrait, viewportSize: size, zNear: 0.001, zFar: 100)
    let viewMatrix = camera.viewMatrix(for: .portrait)
    let mvp = projection * viewMatrix * anchor.transform
    let mirror = simd_float4x4(diagonal: [-1, 1, 1, 1])

    let landmarks = ClownLandmarks(vertices: vertices, topology: t)
    let jawOpen = anchor.blendShapes[.jawOpen]?.floatValue ?? 0
    // The eyes bulge more when the mouth opens.
    warp.eyeScale = 1.1 + 0.5 * jawOpen

    // The fill centers of the holes.
    let centers = [landmarks.eyeA, landmarks.eyeB, landmarks.mouth]
    var out = [FaceVertex]()
    out.reserveCapacity(t.vertexCount)
    for i in 0..<t.vertexCount {
      let p = i < t.meshVertexCount ? vertices[i] : centers[i - t.meshVertexCount]
      let original = mvp * SIMD4<Float>(p, 1)
      let ndc = SIMD2<Float>(original.x, original.y) / max(original.w, 1e-6)
      let uv = imageUV((ndc.x + 1) / 2, (1 - ndc.y) / 2)
      let q = ClownLensMath.deform(p, landmarks: landmarks, warp: warp)
      let clip = mirror * (mvp * SIMD4<Float>(q, 1))
      out.append(
        FaceVertex(
          clip: clip, uv: uv, extra: [t.edgeWeight[i], t.hole[i]], local: SIMD4<Float>(q, 1)))
    }
    guard
      let vb = device.makeBuffer(bytes: out, length: out.count * MemoryLayout<FaceVertex>.stride)
    else { return }

    var uniforms = FaceUniforms(
      eyeA: SIMD4<Float>(landmarks.eyeA, 0),
      eyeB: SIMD4<Float>(landmarks.eyeB, 0),
      mouth: SIMD4<Float>(landmarks.mouth, landmarks.mouthHalfWidth),
      params: [Float(CACurrentMediaTime() - startTime), brightness, 1 + 0.35 * warp.eyeScale, 0])

    enc.setRenderPipelineState(facePipeline)
    enc.setDepthStencilState(depth)
    enc.setVertexBuffer(vb, offset: 0, index: 0)
    enc.setFragmentBytes(&uniforms, length: MemoryLayout<FaceUniforms>.stride, index: 0)
    enc.drawIndexedPrimitives(
      type: .triangle, indexCount: t.indices.count, indexType: .uint16,
      indexBuffer: indexBuffer, indexBufferOffset: 0)

    // The spheres: the nose and the wig.
    func world(_ local: SIMD3<Float>) -> SIMD3<Float> {
      let w = anchor.transform * SIMD4<Float>(local, 1)
      return [w.x, w.y, w.z]
    }
    var spheres: [SphereInstance] = []
    let noseRadius: Float = 0.021 * (1 + 0.75 * jawOpen)
    let nose = vertices[t.noseTip] + SIMD3<Float>(0, -0.002, noseRadius * 0.45)
    spheres.append(
      SphereInstance(
        centerRadius: SIMD4<Float>(world(nose), noseRadius), color: [0.88, 0.03, 0.05, 0]))
    for (anchorIndex, sign) in [(t.templeA, Float(-1)), (t.templeB, Float(1))] {
      let base = vertices[anchorIndex]
      for puff in ClownLensMath.sidePuffs {
        let offset = SIMD3<Float>(puff.offset.x * sign, puff.offset.y, puff.offset.z)
        spheres.append(
          SphereInstance(
            centerRadius: SIMD4<Float>(world(base + offset), puff.radius),
            color: SIMD4<Float>(puff.color, 1)))
      }
    }
    for puff in ClownLensMath.topPuffs {
      spheres.append(
        SphereInstance(
          centerRadius: SIMD4<Float>(world(vertices[t.top] + puff.offset), puff.radius),
          color: SIMD4<Float>(puff.color, 1)))
    }

    var sphereUniforms = SphereUniforms(
      viewProjection: mirror * projection * viewMatrix, view: viewMatrix,
      params: [brightness, 0, 0, 0])
    enc.setRenderPipelineState(spherePipeline)
    enc.setDepthStencilState(depth)
    enc.setVertexBuffer(sphereVertices, offset: 0, index: 0)
    enc.setVertexBytes(
      spheres, length: spheres.count * MemoryLayout<SphereInstance>.stride, index: 1)
    enc.setVertexBytes(&sphereUniforms, length: MemoryLayout<SphereUniforms>.stride, index: 2)
    enc.setFragmentBytes(&sphereUniforms, length: MemoryLayout<SphereUniforms>.stride, index: 2)
    enc.drawIndexedPrimitives(
      type: .triangle, indexCount: sphereIndexCount, indexType: .uint16,
      indexBuffer: sphereIndices, indexBufferOffset: 0, instanceCount: spheres.count)
  }

  private func capture(
    _ source: MTLTexture, commandBuffer cmd: MTLCommandBuffer, done: @escaping (Data?) -> Void
  ) {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: source.pixelFormat, width: source.width, height: source.height,
      mipmapped: false)
    d.storageMode = .shared
    d.usage = [.shaderRead]
    guard let copy = device.makeTexture(descriptor: d), let blit = cmd.makeBlitCommandEncoder()
    else {
      done(nil)
      return
    }
    blit.copy(from: source, to: copy)
    blit.endEncoding()
    cmd.addCompletedHandler { _ in
      let data = Self.png(from: copy)
      DispatchQueue.main.async { done(data) }
    }
  }

  private static func png(from texture: MTLTexture) -> Data? {
    let w = texture.width
    let h = texture.height
    let rowBytes = w * 4
    var bytes = [UInt8](repeating: 0, count: rowBytes * h)
    texture.getBytes(
      &bytes, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    let info =
      CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
      let image = CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    return UIImage(cgImage: image).pngData()
  }

  private static func texture(
    _ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, cache: CVMetalTextureCache
  ) -> CVMetalTexture? {
    let w = CVPixelBufferGetWidthOfPlane(buffer, plane)
    let h = CVPixelBufferGetHeightOfPlane(buffer, plane)
    var out: CVMetalTexture?
    let status = CVMetalTextureCacheCreateTextureFromImage(
      nil, cache, buffer, nil, format, w, h, plane, &out)
    return status == kCVReturnSuccess ? out : nil
  }
}

// MARK: - Shaders

enum ClownLensShaders {
  static let source = """
    #include <metal_stdlib>
    using namespace metal;

    float3 cameraRGB(texture2d<float> yTex, texture2d<float> cTex, float2 uv) {
      constexpr sampler s(address::clamp_to_edge, filter::linear);
      float y = yTex.sample(s, uv).r;
      float2 cbcr = cTex.sample(s, uv).rg;
      const float4x4 m = float4x4(
        float4(1.0, 1.0, 1.0, 0.0),
        float4(0.0, -0.3441, 1.7720, 0.0),
        float4(1.4020, -0.7141, 0.0, 0.0),
        float4(-0.7010, 0.5291, -0.8860, 1.0));
      return saturate((m * float4(y, cbcr, 1.0)).rgb);
    }

    // ---- Camera image ----

    struct BgVertex { float2 ndc; float2 uv; };
    struct BgOut { float4 position [[position]]; float2 uv; };

    vertex BgOut bgVertex(uint vid [[vertex_id]], constant BgVertex* v [[buffer(0)]]) {
      BgOut o;
      o.position = float4(v[vid].ndc, 0.0, 1.0);
      o.uv = v[vid].uv;
      return o;
    }

    fragment float4 bgFragment(BgOut in [[stage_in]],
                               texture2d<float> yTex [[texture(0)]],
                               texture2d<float> cTex [[texture(1)]]) {
      return float4(cameraRGB(yTex, cTex, in.uv), 1.0);
    }

    // ---- Face mesh: warp and paint ----

    struct FaceVertex { float4 clip; float2 uv; float2 extra; float4 local; };
    struct FaceUniforms { float4 eyeA; float4 eyeB; float4 mouth; float4 params; };
    struct FaceOut {
      float4 position [[position]];
      float2 uv [[center_no_perspective]];
      float edge;
      float hole;
      float3 local;
    };

    vertex FaceOut faceVertex(uint vid [[vertex_id]], const device FaceVertex* v [[buffer(0)]]) {
      FaceOut o;
      o.position = v[vid].clip;
      o.uv = v[vid].uv;
      o.edge = v[vid].extra.x;
      o.hole = v[vid].extra.y;
      o.local = v[vid].local.xyz;
      return o;
    }

    // Coverage of a shape from its signed distance (negative inside).
    float cover(float d) {
      float aa = max(fwidth(d), 1e-5);
      return 1.0 - smoothstep(-aa, aa, d);
    }

    float ellipseSD(float2 p, float2 r) {
      return (length(p / r) - 1.0) * min(r.x, r.y);
    }

    float diamondSD(float2 p, float2 r) {
      return (abs(p.x) / r.x + abs(p.y) / r.y - 1.0) * min(r.x, r.y) * 0.7;
    }

    float3 layer(float3 base, float3 color, float a) {
      return mix(base, color, saturate(a));
    }

    fragment float4 faceFragment(FaceOut in [[stage_in]],
                                 texture2d<float> yTex [[texture(0)]],
                                 texture2d<float> cTex [[texture(1)]],
                                 constant FaceUniforms& u [[buffer(0)]]) {
      float3 cam = cameraRGB(yTex, cTex, in.uv);
      float luma = dot(cam, float3(0.299, 0.587, 0.114));
      // The paint keeps the light and shadow of the real skin.
      float shade = clamp(0.25 + 1.0 * luma, 0.0, 1.15) * u.params.y;

      float skin = smoothstep(0.0, 1.0, in.edge) * (1.0 - smoothstep(0.0, 0.12, in.hole));
      float2 p = in.local.xy;
      float s = u.params.z;

      float3 white = float3(1.0, 0.97, 0.94) * shade;
      float3 black = float3(0.05, 0.04, 0.05) * shade;
      float3 red = float3(0.86, 0.04, 0.07) * shade;
      float3 blue = float3(0.12, 0.38, 0.98) * shade;
      float3 pink = float3(1.0, 0.25, 0.42) * shade;

      float3 col = layer(cam, white, 0.92 * skin);

      for (int i = 0; i < 2; i++) {
        float2 eye = (i == 0 ? u.eyeA : u.eyeB).xy;
        float2 q = p - eye;
        // High, surprised brows.
        float2 bc = q - float2(0.0, -0.004);
        float R = 0.036 * s;
        float arc = abs(length(bc) - R) - 0.0024;
        float top = smoothstep(R * 0.55, R * 0.8, bc.y);
        col = layer(col, black, cover(arc) * top * skin);
        // Blue diamonds with a black outline.
        float dd = diamondSD(q, float2(0.020, 0.040) * s);
        col = layer(col, black, cover(dd - 0.0016) * skin);
        col = layer(col, blue, cover(dd) * skin);
        // Pink cheeks.
        float side = i == 0 ? -1.0 : 1.0;
        float cheek = length(q - float2(0.012 * side, -0.040)) - 0.013;
        col = layer(col, pink, 0.75 * cover(cheek) * skin);
      }

      // A black tear under the first eye.
      float2 tq = p - (u.eyeA.xy + float2(-0.004, -0.052 * s));
      float tear = ellipseSD(tq + float2(0.0, 0.0), float2(0.0042, 0.0065));
      col = layer(col, black, cover(tear) * skin);

      // A huge sad mouth: the corners go down.
      float2 mq = p - u.mouth.xy;
      float rx = u.mouth.w * 1.45 + 0.010;
      float ry = 0.014;
      mq.y += 0.013 * (mq.x / rx) * (mq.x / rx);
      float md = ellipseSD(mq, float2(rx, ry));
      col = layer(col, black, cover(md - 0.0018) * skin);
      col = layer(col, red, cover(md) * skin);

      return float4(col, 1.0);
    }

    // ---- Spheres: nose and wig ----

    struct SphereInstance { float4 centerRadius; float4 color; };
    struct SphereUniforms { float4x4 viewProjection; float4x4 view; float4 params; };
    struct SphereOut {
      float4 position [[position]];
      float3 normal;
      float3 color;
      float frizz;
      float3 unit;
    };

    vertex SphereOut sphereVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                  const device float4* unit [[buffer(0)]],
                                  constant SphereInstance* inst [[buffer(1)]],
                                  constant SphereUniforms& u [[buffer(2)]]) {
      SphereInstance s = inst[iid];
      float3 n = unit[vid].xyz;
      float3 world = s.centerRadius.xyz + n * s.centerRadius.w;
      SphereOut o;
      o.position = u.viewProjection * float4(world, 1.0);
      o.normal = (u.view * float4(n, 0.0)).xyz;
      o.color = s.color.rgb;
      o.frizz = s.color.a;
      o.unit = n;
      return o;
    }

    fragment float4 sphereFragment(SphereOut in [[stage_in]],
                                   constant SphereUniforms& u [[buffer(2)]]) {
      float3 n = normalize(in.normal);
      // Frizzy hair: a bumpy normal.
      float3 k = in.unit * 55.0;
      float3 bump = float3(sin(k.y + 3.0 * k.z), sin(k.z + 2.0 * k.x), sin(k.x + 2.5 * k.y));
      n = normalize(n + 0.35 * in.frizz * bump);
      float3 l = normalize(float3(-0.35, 0.6, 0.75));
      float diffuse = max(dot(n, l), 0.0);
      float3 h = normalize(l + float3(0.0, 0.0, 1.0));
      float shine = mix(60.0, 12.0, in.frizz);
      float spec = pow(max(dot(n, h), 0.0), shine) * mix(0.75, 0.18, in.frizz);
      float rim = pow(1.0 - saturate(n.z), 2.0) * 0.12;
      float3 c = in.color * (0.32 + 0.78 * diffuse) * u.params.x + spec + rim;
      return float4(saturate(c), 1.0);
    }
    """
}
