// Windows open and close the way the boot splash's snowflake does: the window turns into
// squares about 10 logical pixels across, which shrink and fade in random order. niri.glsl and
// umbriel.glsl call it from each compositor's own entry point. GLSL ES 1.00, and no double
// quotes, since niri takes it inside a KDL raw string.

// arithmetic only: Umbriel replaces sin with a macro, which would change a sin-based hash
float eph_hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

// uv: 0 to 1 across the window; size: the window in logical pixels; gone: 0 while it's all
// there, 1 once it's gone. Gives where to sample (xy, 0 to 1) and how much of it to keep (z).
vec3 eph_dissolve(vec2 uv, vec2 size, float gone, float seed) {
    float cell = 10.0;
    vec2 px = uv * size;
    vec2 id = floor(px / cell);
    vec2 centre = (id + 0.5) * cell;
    // the first part turns the window into squares; then each square goes at its own time
    float mosaic = smoothstep(0.0, 0.3, gone);
    float start = 0.15 + 0.65 * eph_hash(id + seed * 97.0);
    float t = smoothstep(start, start + 0.2, gone);
    vec2 d = abs(px - centre) / cell;
    float inside = step(max(d.x, d.y), 0.5 * (1.0 - t));
    vec2 at = clamp(mix(px, centre, mosaic) / size, 0.0, 1.0);
    return vec3(at, inside * (1.0 - t));
}
