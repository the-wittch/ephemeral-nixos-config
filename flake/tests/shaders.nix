{
  perSystem =
    { pkgs, ... }:
    let
      dissolve = ../../modules/desktop/dissolve;
      niri = "${pkgs.niri.src}/src/render_helpers/shaders";
      # what Umbriel puts around an animation effect (umbrielfx/render/fx_renderer/effect_shader.c),
      # cut down to what ours reads
      umbrielHead = pkgs.writeText "umbriel-head.frag" ''
        precision highp float;
        #define sin(x) sin(mod((x), 6.283185307179586))
        #define cos(x) cos(mod((x), 6.283185307179586))
        varying vec2 v_texcoord;
        uniform sampler2D umbriel_texture;
        uniform mat3 umbriel_sample_matrix;
        uniform vec2 umbriel_size;
        vec4 umbriel_sample(vec2 uv) {
          vec2 p = (vec3(uv, 1.0) * umbriel_sample_matrix).xy;
          return texture2D(umbriel_texture, p);
        }
        uniform float umbriel_progress;
        uniform float umbriel_linear_progress;
        uniform float umbriel_direction;
        uniform vec4 umbriel_random_seed;
        #define umbriel_clamped_progress clamp(umbriel_progress, 0.0, 1.0)
      '';
    in
    {
      # A shader that doesn't compile is only a warning at runtime, and the compositor quietly
      # falls back to its own animation; this makes it fail here instead. niri's open and close
      # shaders are compiled between niri's own prelude and epilogue files.
      checks.shaders =
        pkgs.runCommand "shaders"
          {
            nativeBuildInputs = [ pkgs.glslang ];
          }
          ''
            frag() {
              local out=$1
              shift
              { echo '#version 100'; cat "$@"; } >"$out.frag"
              glslangValidator -S frag "$out.frag"
            }
            frag niri-open ${niri}/open_prelude.frag ${dissolve}/core.glsl ${dissolve}/niri.glsl ${niri}/open_epilogue.frag
            frag niri-close ${niri}/close_prelude.frag ${dissolve}/core.glsl ${dissolve}/niri.glsl ${niri}/close_epilogue.frag
            printf '\nvoid main() { gl_FragColor = animation(v_texcoord); }\n' >umbriel-tail.frag
            frag umbriel ${umbrielHead} ${dissolve}/core.glsl ${dissolve}/umbriel.glsl umbriel-tail.frag
            # niri takes the shader inside a KDL raw string, which ends at the first double quote
            ! grep -q '"' ${dissolve}/core.glsl ${dissolve}/niri.glsl
            touch $out
          '';
    };
}
