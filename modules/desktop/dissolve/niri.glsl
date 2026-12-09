// niri's entry points: its open and close animations each compile this after core.glsl

vec4 eph_window(vec3 coords_geo, vec3 size_geo, float gone) {
    if (coords_geo.x < 0.0 || coords_geo.x > 1.0 || coords_geo.y < 0.0 || coords_geo.y > 1.0)
        return vec4(0.0);
    vec3 d = eph_dissolve(coords_geo.xy, size_geo.xy, gone, niri_random_seed);
    vec3 tex = niri_geo_to_tex * vec3(d.xy, 1.0);
    return texture2D(niri_tex, tex.st) * d.z;
}

vec4 open_color(vec3 coords_geo, vec3 size_geo) {
    return eph_window(coords_geo, size_geo, 1.0 - niri_clamped_progress);
}

vec4 close_color(vec3 coords_geo, vec3 size_geo) {
    return eph_window(coords_geo, size_geo, niri_clamped_progress);
}
