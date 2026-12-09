// Umbriel's entry point, for windows_in and windows_out; core.glsl comes first

vec4 animation(vec2 uv) {
    float gone = umbriel_direction > 0.0 ? 1.0 - umbriel_clamped_progress : umbriel_clamped_progress;
    vec3 d = eph_dissolve(uv, umbriel_size, gone, umbriel_random_seed.x);
    return umbriel_sample(d.xy) * d.z;
}
