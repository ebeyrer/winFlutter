import simd

/// The fixed data of the ARKit face mesh for the clown lens.
///
/// ARKit gives the same triangles for each frame. Only the vertex positions
/// change. This type finds the holes of the mesh (the eyes and the mouth)
/// one time. It fills each hole with a fan of triangles, so that the warp
/// also moves the real eyes and the real mouth.
///
/// All positions are in face-local units (meters). +y is up and +z points
/// out of the face, to the camera.
struct ClownFaceTopology {
  /// The vertex count of the ARKit mesh. The fill centers come after these.
  let meshVertexCount: Int

  /// The triangle indices: the ARKit triangles, then the hole fans.
  let indices: [UInt16]

  /// The boundary loops. Each loop is a list of vertex indices.
  let outer: [Int]
  let eyeA: [Int]
  let eyeB: [Int]
  let mouth: [Int]

  /// For each vertex (with the 3 fill centers): 0 on the outer edge of the
  /// mesh, 1 at 5 or more edges from it. The paint fades out at the edge.
  let edgeWeight: [Float]

  /// For each vertex: 1 at a fill center (inside an eye or the mouth), else 0.
  let hole: [Float]

  /// The vertex at the tip of the nose.
  let noseTip: Int

  /// The outer-edge vertices at the two temples and at the top.
  let templeA: Int
  let templeB: Int
  let top: Int

  /// The total vertex count: the mesh vertices and the 3 fill centers.
  var vertexCount: Int { meshVertexCount + 3 }

  /// Returns nil if the mesh does not have one outer edge and three holes.
  init?(vertices: [SIMD3<Float>], triangles: [Int]) {
    let n = vertices.count
    guard n > 0, n + 3 <= Int(UInt16.max), triangles.count % 3 == 0 else { return nil }

    let loops = ClownLensMath.boundaryLoops(triangles: triangles)
    guard loops.count >= 4 else { return nil }

    // The outer loop has the most vertices. The three largest of the other
    // loops are the holes.
    let sorted = loops.sorted { $0.count > $1.count }
    let outer = sorted[0]
    let holes = Array(sorted[1...3])

    func centroid(_ loop: [Int]) -> SIMD3<Float> {
      loop.reduce(SIMD3<Float>(repeating: 0)) { $0 + vertices[$1] } / Float(loop.count)
    }
    // The mouth is the lowest hole. The eyes are the other two.
    let byHeight = holes.sorted { centroid($0).y < centroid($1).y }
    let mouth = byHeight[0]
    let eyes = byHeight[1...2].sorted { centroid($0).x < centroid($1).x }

    // Fans: each hole gets a center vertex.
    var indices = triangles.map { UInt16($0) }
    for (k, loop) in [eyes[0], eyes[1], mouth].enumerated() {
      let center = UInt16(n + k)
      for i in 0..<loop.count {
        indices.append(UInt16(loop[i]))
        indices.append(UInt16(loop[(i + 1) % loop.count]))
        indices.append(center)
      }
    }

    // Edge weight: the edge count from the outer loop (breadth-first).
    var neighbors = [[Int]](repeating: [], count: n)
    for t in stride(from: 0, to: triangles.count, by: 3) {
      let a = triangles[t], b = triangles[t + 1], c = triangles[t + 2]
      neighbors[a] += [b, c]
      neighbors[b] += [a, c]
      neighbors[c] += [a, b]
    }
    var hops = [Int](repeating: Int.max, count: n)
    var queue = outer
    for v in outer { hops[v] = 0 }
    var head = 0
    while head < queue.count {
      let v = queue[head]
      head += 1
      for w in neighbors[v] where hops[w] == Int.max {
        hops[w] = hops[v] + 1
        queue.append(w)
      }
    }
    var edgeWeight = hops.map { $0 == Int.max ? Float(1) : min(Float($0) / 5, 1) }
    edgeWeight += [1, 1, 1]
    let hole = [Float](repeating: 0, count: n) + [1, 1, 1]

    // The nose tip: the vertex nearest the camera, near the center line.
    var noseTip = 0
    var bestZ = -Float.greatestFiniteMagnitude
    for (i, v) in vertices.enumerated() where abs(v.x) < 0.012 && v.z > bestZ {
      bestZ = v.z
      noseTip = i
    }

    // Temples: the outer vertices with the smallest and largest x, at or
    // above the eye line.
    let eyeY = (centroid(eyes[0]).y + centroid(eyes[1]).y) / 2
    let upper = outer.filter { vertices[$0].y > eyeY - 0.015 }
    let side = upper.isEmpty ? outer : upper
    let templeA = side.min { vertices[$0].x < vertices[$1].x } ?? outer[0]
    let templeB = side.max { vertices[$0].x < vertices[$1].x } ?? outer[0]
    let top = outer.max { vertices[$0].y < vertices[$1].y } ?? outer[0]

    self.meshVertexCount = n
    self.indices = indices
    self.outer = outer
    self.eyeA = eyes[0]
    self.eyeB = eyes[1]
    self.mouth = mouth
    self.edgeWeight = edgeWeight
    self.hole = hole
    self.noseTip = noseTip
    self.templeA = templeA
    self.templeB = templeB
    self.top = top
  }
}

/// The values of the clown face warp.
struct ClownWarp {
  /// The added magnification at the center of each eye. Keep it below 3,
  /// so that the mesh does not fold.
  var eyeScale: Float = 1.15
  /// The eye area radius, as a fraction of the eye distance.
  var eyeRadius: Float = 0.42
  /// The added width at the center of the mouth. Keep it below 1.25.
  var mouthStretch: Float = 0.5
  /// The half size of the mouth area, in meters.
  var mouthArea = SIMD2<Float>(0.042, 0.026)
}

/// The landmarks of one frame, in face-local units.
struct ClownLandmarks {
  var eyeA: SIMD3<Float>
  var eyeB: SIMD3<Float>
  var mouth: SIMD3<Float>
  var mouthHalfWidth: Float

  var eyeDistance: Float { simd_distance(eyeA, eyeB) }

  init(vertices: [SIMD3<Float>], topology t: ClownFaceTopology) {
    func centroid(_ loop: [Int]) -> SIMD3<Float> {
      loop.reduce(SIMD3<Float>(repeating: 0)) { $0 + vertices[$1] } / Float(loop.count)
    }
    eyeA = centroid(t.eyeA)
    eyeB = centroid(t.eyeB)
    mouth = centroid(t.mouth)
    let xs = t.mouth.map { vertices[$0].x }
    mouthHalfWidth = ((xs.max() ?? 0) - (xs.min() ?? 0)) / 2
  }
}

enum ClownLensMath {
  /// Finds the boundary loops of a triangle mesh.
  ///
  /// A boundary edge is an edge of one triangle only. The function follows
  /// the boundary edges in their triangle direction to make closed loops.
  static func boundaryLoops(triangles: [Int]) -> [[Int]] {
    struct Edge: Hashable {
      let a: Int
      let b: Int
    }
    var directed = Set<Edge>()
    for t in stride(from: 0, to: triangles.count - 2, by: 3) {
      let a = triangles[t], b = triangles[t + 1], c = triangles[t + 2]
      directed.insert(Edge(a: a, b: b))
      directed.insert(Edge(a: b, b: c))
      directed.insert(Edge(a: c, b: a))
    }
    var next = [Int: Int]()
    for e in directed where !directed.contains(Edge(a: e.b, b: e.a)) {
      next[e.a] = e.b
    }
    var loops: [[Int]] = []
    var used = Set<Int>()
    for start in next.keys.sorted() where !used.contains(start) {
      var loop: [Int] = []
      var v = start
      while !used.contains(v), let w = next[v] {
        used.insert(v)
        loop.append(v)
        v = w
      }
      if loop.count >= 3 && v == start { loops.append(loop) }
    }
    return loops
  }

  /// Moves a face-local point for the clown warp. Only x and y change.
  ///
  /// The eyes get larger: each point near an eye moves away from the eye
  /// center. The mouth gets wider. The edges of the areas do not move, so the
  /// outer edge of the mesh stays on the real face.
  static func deform(_ p: SIMD3<Float>, landmarks l: ClownLandmarks, warp: ClownWarp)
    -> SIMD3<Float>
  {
    var q = p

    // Mouth: x moves away from the mouth center.
    let m = SIMD2<Float>(q.x - l.mouth.x, q.y - l.mouth.y) / warp.mouthArea
    let e = simd_length_squared(m)
    if e < 1 {
      let w = (1 - e) * (1 - e)
      q.x = l.mouth.x + (q.x - l.mouth.x) * (1 + warp.mouthStretch * w)
    }

    // Eyes: d -> d * (1 + k * (1 - d/r)^2).
    let r = l.eyeDistance * warp.eyeRadius
    if r > 0 {
      for c in [l.eyeA, l.eyeB] {
        let v = SIMD2<Float>(q.x - c.x, q.y - c.y)
        let d = simd_length(v)
        if d < r {
          let t = d / r
          let f = 1 + warp.eyeScale * (1 - t) * (1 - t)
          q.x = c.x + v.x * f
          q.y = c.y + v.y * f
        }
      }
    }
    return q
  }

  /// One curl of the wig, in face-local units.
  struct Curl {
    let center: SIMD3<Float>
    let radius: Float
    /// The color, with the shadow of the cloud already in it.
    let color: SIMD3<Float>
  }

  static let wigColors: [SIMD3<Float>] = [
    [1.0, 0.42, 0.04], [0.93, 0.26, 0.04], [1.0, 0.56, 0.10], [0.98, 0.34, 0.06],
  ]

  /// Builds a curly clown wig: a dense cloud of small curls over each ear and
  /// a small tuft on top. The curls near the middle of a cloud are darker, so
  /// the cloud looks soft and deep.
  ///
  /// The output does not change from one call to the next (a fixed seed).
  static func wigCurls(temple a: SIMD3<Float>, temple b: SIMD3<Float>, top: SIMD3<Float>)
    -> [Curl]
  {
    var seed: UInt64 = 0x5EED_C10E
    func random() -> Float {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Float(seed >> 40) / Float(1 << 24)
    }

    var curls: [Curl] = []
    func cloud(center: SIMD3<Float>, radii: SIMD3<Float>, count: Int, keep: (SIMD3<Float>) -> Bool) {
      var made = 0
      var tries = 0
      while made < count && tries < count * 20 {
        tries += 1
        let d = SIMD3<Float>(random() * 2 - 1, random() * 2 - 1, random() * 2 - 1)
        let len = simd_length(d)
        guard len > 0.05, len <= 1 else { continue }
        // Push most curls to the outside of the cloud, so it looks full.
        let r = 0.55 + 0.45 * pow(random(), 0.5)
        let unit = d / len
        let p = center + unit * radii * r
        guard keep(p) else { continue }
        let shadow = 0.45 + 0.55 * r
        let base = wigColors[Int(random() * Float(wigColors.count)) % wigColors.count]
        curls.append(Curl(center: p, radius: 0.0065 + 0.0045 * random(), color: base * shadow))
        made += 1
      }
    }

    for t in [a, b] {
      let side: Float = t.x < 0 ? -1 : 1
      let center = t + SIMD3<Float>(side * 0.030, -0.012, -0.040)
      cloud(center: center, radii: [0.038, 0.055, 0.050], count: 170) { p in
        // Keep the curls off the face.
        side * (p.x - t.x) > -0.004
      }
    }
    cloud(center: top + SIMD3<Float>(0, 0.016, -0.018), radii: [0.026, 0.016, 0.020], count: 45) {
      _ in true
    }
    return curls
  }
}
