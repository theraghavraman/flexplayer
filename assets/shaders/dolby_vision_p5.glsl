//!HOOK NATIVE
//!BIND HOOKED
//!DESC Dolby Vision profile 5 to HDR10

// Profile 5 stores IPT-PQ-c2 colour, which the engine reads as ordinary YCbCr
// and shows green or purple. This turns it into full-range BT.2020 YCbCr with
// the PQ curve, using the fixed profile 5 matrices. The per-scene brightness
// metadata is not applied. The "format" filter set by the app tells the engine
// what the result is.
const mat3 IPT_TO_LMS = mat3(1.0000000, 1.0000000, 1.0000000, 0.0975342, -0.1138916, 0.0325928, 0.2052002, 0.1331787, -0.6768799);
const mat3 LMS_TO_RGB = mat3(3.2387585, -0.7193106, -0.0028328, -2.3255600, 1.8782342, -0.0715728, 0.0867407, -0.1590020, 1.0744987);
const float M1 = 0.1593017578125, M2 = 78.84375, C1 = 0.8359375, C2 = 18.8515625, C3 = 18.6875;

vec3 pq_to_linear(vec3 v) {
    vec3 p = pow(clamp(v, 0.0, 1.0), vec3(1.0 / M2));
    return pow(max(p - C1, 0.0) / (C2 - C3 * p), vec3(1.0 / M1));
}

vec3 linear_to_pq(vec3 v) {
    vec3 p = pow(clamp(v, 0.0, 1.0), vec3(M1));
    return pow((C1 + C2 * p) / (1.0 + C3 * p), vec3(M2));
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    const float mid = 512.0 / 1023.0;
    vec3 lms = pq_to_linear(IPT_TO_LMS * vec3(c.x, c.y - mid, c.z - mid));
    vec3 rgb = linear_to_pq(LMS_TO_RGB * lms);
    float y = dot(rgb, vec3(0.2627, 0.6780, 0.0593));
    return vec4(y, (rgb.b - y) / 1.8814 + mid, (rgb.r - y) / 1.4746 + mid, 1.0);
}
