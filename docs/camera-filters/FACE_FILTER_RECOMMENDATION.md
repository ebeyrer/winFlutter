# Face filters that change the face shape

Status: prototype on branch `release/testflight-build-3`.
Date: 2026-12-09.

## Summary

Use the Apple Vision landmarks that the app has now. Add a mesh warp in Dart
(`ui.Vertices`) to change the face shape. Do not add an SDK now.

The prototype adds two warp filters to the clown cam: "Big eyes" and "Alien".
The "Clown" filter (the flat mask) stays as the default.

![Clown, Big eyes, Alien on a test face](face_warp_demo.png)

## How the camera filter works now

The clown cam is the sheet `ClownCamGateSheet`
(`lib/ui/components/clown_cam_gate_sheet.dart`). The user must take a clown
selfie to end a focus session early.

1. The `camera` plugin shows the front camera with `CameraPreview`.
2. The sheet streams BGRA frames. About 15 frames each second go to the
   native plugin `FaceLandmarksPlugin.swift` on the channel
   `wintheyear/face_landmarks`.
3. The plugin uses Apple Vision (`VNDetectFaceLandmarksRequest`). It returns
   the eyes, the nose, the lips and the face contour (`FaceGeometry`).
4. `ClownMaskPainter` paints a flat mask on top of the preview.
5. The photo gets the same mask and a caption band.

The mask is an overlay. It does not change the face. The video texture of
`CameraPreview` cannot change its shape in Flutter.

## Options

| Option | Quality | Frame rate | App size | Cost | Android |
|---|---|---|---|---|---|
| A. Vision landmarks + Dart mesh warp (chosen) | Good for 2D morphs (eyes, jaw, nose). No 3D masks. | 30 fps paint. Landmarks at about 15 fps. | 0 MB | Free | Needs ML Kit on Android |
| B. ARKit face tracking (`ARFaceAnchor`, 1,220 vertex mesh) in a native view | Best on iOS. 3D masks, light, depth. | 60 fps | Small | Free | No. Needs ARCore Augmented Faces for Android. |
| C. ML Kit face mesh (`google_mlkit_face_mesh_detection`, 468 points) + shader | Good. | 20-30 fps | About 10-20 MB | Free | The plugin is Android only (beta). |
| D. MediaPipe Face Landmarker (478 points) | Good. Same on both platforms. | 30 fps on new phones | About 5-10 MB | Free | Yes. No official Flutter plugin. Needs platform code. |
| E. DeepAR or Banuba SDK | Very good. Many effects ready. | 30-60 fps | 15-40 MB | Paid. Licence per monthly user. | Yes |

Notes:

- B needs a TrueDepth camera (iPhone X and later). It needs a native
  `ARSCNView` in a `UiKitView`, so the Flutter camera code does not apply.
  The best choice for 3D masks.
- C: the face mesh plugin does not support iOS. That removes it for the
  TestFlight target.
- E gives the best effects in the shortest time. The cost and the size are
  high for one feature.

## Recommendation

Use option A now. It ships with no new package and no new native code. It
uses the landmarks that the app has today.

If the team wants 3D masks (a mask that follows the face mesh), add option B
next for iOS. Keep option A as the fallback for phones without TrueDepth.
For Android, use option D, because ML Kit face mesh has no iOS support.

## How the prototype works

Code: `lib/features/clown/face_warp.dart`.

1. In a warp filter, the sheet converts each BGRA frame to a `ui.Image`
   (`decodeImageFromPixels`).
2. `FaceWarpField` changes each image point:
   - Big eyes: each point near an eye moves away from the eye center. The new
     distance is `d * (1 + k * (1 - d/r)^2)`. The edge of the eye area does
     not move. The mesh does not fold while `k < 3`.
   - Slim (Alien): each point of the lower face moves to the center line of
     the face. The math uses face-local axes, so it follows head roll.
3. `buildWarpMesh` makes a 48 x 64 grid. The texture coordinates are the
   grid points. The positions are the warped grid points.
4. `canvas.drawVertices` with an `ImageShader` draws the warped image.
5. The photo gets the same warp, with the landmarks of the still.

The front camera stream is a mirror image, but the Vision points are not.
`FaceWarpField` flips x when `mirror` is true.

## Limits of the prototype

- The landmarks come at about 15 fps and the frames at 30 fps. Fast head
  movement makes the warp lag a little. Smooth the points between frames to
  make it better.
- The software renderer in tests shows thin seams between the triangles.
  Check the seams on a device with Impeller.
- The iOS Simulator has no camera. Test the live preview on a device.
- Android has no landmarks plugin. On Android, the warp filters show the
  plain preview.

## Test

- `test/clown/face_warp_test.dart` tests the warp math, the mesh and the
  pixels of a warped test face.
- Run the test with `FACE_WARP_DEMO_DIR=<folder>` to write the demo images.
