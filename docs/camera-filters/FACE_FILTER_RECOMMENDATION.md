# Clown cam face filter

Status: ARKit lens on branch `release/testflight-build-3`. Test it on a device.
Date: 2026-12-09.

## Summary

The clown cam now uses an ARKit lens on iPhones with a TrueDepth camera
(iPhone X and later, not the SE). The lens is one filter. It changes the face
shape and paints clown makeup on the face, as a lens of a camera app does.

Phones without TrueDepth use the old camera path. On iOS, that path warps
the eyes and paints the flat mask on top.

## Why the first filters looked bad

These five items stopped the first version from looking like a real lens:

1. **2D points only.** Apple Vision gives about 70 2D points, with no depth.
   A mask from 2D points looks flat. It does not turn with the head in 3D.
2. **Slow and late points.** Vision ran on about 15 frames each second. The
   frames went through a platform channel first. The mask lagged behind the
   face.
3. **Drawings, not paint.** The mask was vector shapes on top of the video.
   It did not use the light of the real skin, so it looked like a sticker.
4. **The video could not change shape.** `CameraPreview` is a texture.
   Flutter can only draw it as a flat rectangle. The warp had to copy each
   frame into Dart and decode it again.
5. **No 3D objects.** A real nose or wig needs 3D models with light.

## What the ARKit lens does

ARKit gives a 3D face mesh of 1,220 points at 60 fps. The TrueDepth camera
measures depth, so the mesh follows the real face shape and expressions. The
lens renders each frame with Metal in a native view:

1. **Camera image.** The full camera frame, as a mirror image.
2. **Face warp.** The face mesh draws the camera image on itself. The lens
   moves the mesh points: the eyes get about 2x larger and the mouth gets
   wider. The edge of the mesh does not move, so there is no seam. The holes
   of the mesh (eyes, mouth) get filled, so the real eyes and teeth also
   change shape.
3. **Clown makeup.** The paint is drawn on the face mesh: a white face, blue
   eye diamonds, high black brows, pink cheeks, a black tear and a huge sad
   red mouth. The paint uses the light and shadow of the real skin, so it
   looks painted on. It fades at the edge of the face.
4. **3D objects.** A shiny red nose and an orange frizzy wig with light and
   shine. Each object follows the head in 3D.
5. **Reactions.** When the user opens the mouth, the nose grows and the eyes
   bulge more.

The photo is the lens frame, as the user sees it. Flutter then adds the
caption band.

## Files

| File | Job |
|---|---|
| `ios/Runner/ClownLensPlugin.swift` | AR session, Metal renderer, shaders, platform view, channel |
| `ios/Runner/ClownLensMath.swift` | Mesh holes, landmarks, warp, wig layout (no ARKit, can be tested on a Mac) |
| `lib/features/clown/clown_lens.dart` | Dart client of the channel `wintheyear/clown_lens` |
| `lib/ui/components/clown_cam_gate_sheet.dart` | Uses the lens if supported, else the old path |
| `lib/features/clown/face_warp.dart` | The Dart warp of the old path |

## Options that we compared

| Option | Quality | App size | Cost | Android |
|---|---|---|---|---|
| ARKit + Metal (chosen for iOS) | Real 3D mesh at 60 fps | 0 MB | Free | No |
| Vision + Dart warp (fallback) | 2D only, lags | 0 MB | Free | Needs ML Kit |
| ML Kit face mesh | Good | 10-20 MB | Free | Android only |
| MediaPipe Face Landmarker | Good, both platforms | 5-10 MB | Free | Yes |
| DeepAR or Banuba | Very good, many effects | 15-40 MB | Paid, per user | Yes |

For Android, use MediaPipe Face Landmarker with the same Metal-style
renderer in OpenGL or Vulkan. A paid SDK is the fast path if the team wants
many lenses and no render code.

## Limits

- The iOS Simulator has no TrueDepth camera. The lens runs on a device only.
- The makeup is drawn with code (distance fields). Artist-made textures
  would look better. The lens can take a texture later.
- The wig is a group of spheres. A real 3D model (USDZ) would look better.

## Tests

- `test/clown/` tests the Dart client, the sheet in lens mode and the old
  warp path.
- `ClownLensMath.swift` was tested with `swiftc` on a synthetic face mesh: it
  finds the holes, the warp does not fold, and the mesh edge does not move.
- The Metal shaders compile with `xcrun metal`.
