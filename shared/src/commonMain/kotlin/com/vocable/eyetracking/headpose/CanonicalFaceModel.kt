package com.vocable.eyetracking.headpose

/**
 * A rigid subset of MediaPipe's canonical 3D face model.
 *
 * Source: mediapipe/modules/face_geometry/data/canonical_face_model.obj
 * Copyright 2020 The MediaPipe Authors. Licensed under the Apache License 2.0.
 * See THIRD_PARTY_NOTICES.md.
 *
 * Units are centimetres. Axes: x to the subject's left (image right when the
 * camera image is not mirrored), y up, z out of the face toward the camera.
 * Vertex numbers are the same as MediaPipe Face Mesh landmark indices.
 *
 * Only points that barely move with expression are used: forehead, nose
 * bridge and tip, eye corners, cheekbones and the sides of the nose. Mouth,
 * jaw, chin, eyelids and eyebrows are left out, so talking, blinking and
 * raising the eyebrows do not tilt the estimated head pose.
 */
internal object CanonicalFaceModel {
    /** Rows of: landmark index, x, y, z. */
    private val rows = floatArrayOf(
        // Nose tip, nose bridge and forehead (centre line)
        1f, 0.000000f, -1.126865f, 7.475604f,
        4f, 0.000000f, -0.463170f, 7.586580f,
        5f, 0.000000f, 0.365669f, 7.242870f,
        6f, 0.000000f, 2.473255f, 5.788627f,
        9f, 0.000000f, 4.885979f, 5.385258f,
        10f, 0.000000f, 8.261778f, 4.481535f,
        151f, 0.000000f, 6.545390f, 5.027311f,
        168f, 0.000000f, 3.271027f, 5.236015f,
        195f, 0.000000f, 1.059413f, 6.774605f,
        197f, 0.000000f, 1.728369f, 6.316750f,
        // Eye corners
        33f, -4.445859f, 2.663991f, 3.173422f,
        133f, -1.856432f, 2.585245f, 3.757904f,
        362f, 1.856432f, 2.585245f, 3.757904f,
        263f, 4.445859f, 2.663991f, 3.173422f,
        // Forehead sides
        108f, -1.619500f, 6.599217f, 4.921106f,
        337f, 1.619500f, 6.599217f, 4.921106f,
        // Cheekbones
        116f, -6.465170f, 0.937119f, 1.689873f,
        345f, 6.465170f, 0.937119f, 1.689873f,
        123f, -6.338145f, -0.529279f, 1.881175f,
        352f, 6.338145f, -0.529279f, 1.881175f,
        50f, -4.765501f, -0.701554f, 3.534632f,
        280f, 4.765501f, -0.701554f, 3.534632f,
        // Sides of the nose
        98f, -1.405627f, -1.714196f, 5.241087f,
        327f, 1.405627f, -1.714196f, 5.241087f,
        129f, -1.785794f, -0.978284f, 4.850470f,
        358f, 1.785794f, -0.978284f, 4.850470f
    )

    val count: Int = rows.size / 4
    val indices: IntArray = IntArray(count) { rows[it * 4].toInt() }
    val x: FloatArray = FloatArray(count) { rows[it * 4 + 1] }
    val y: FloatArray = FloatArray(count) { rows[it * 4 + 2] }
    val z: FloatArray = FloatArray(count) { rows[it * 4 + 3] }

    /** Highest landmark index needed, for bounds checks. */
    val maxIndex: Int = indices.maxOrNull() ?: 0

    const val NOSE_TIP = 1
    const val FOREHEAD = 10
    const val EYE_CORNER_A = 33   // x < 0 in the model
    const val EYE_CORNER_B = 263  // x > 0 in the model
}
