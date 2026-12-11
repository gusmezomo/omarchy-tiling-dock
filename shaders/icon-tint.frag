#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float brightness;
    float contrast;
    float monoMode;
    vec4 tintColor;
};

layout(binding = 1) uniform sampler2D source;

void main() {
    vec4 tex = texture(source, qt_TexCoord0);
    if (tex.a <= 0.0001) {
        fragColor = vec4(0.0);
        return;
    }

    // Qt Quick layer textures use premultiplied alpha.
    vec3 rgb = clamp(tex.rgb / tex.a, 0.0, 1.0);

    // Pure perceptual luminance preserves the natural separation between
    // saturated colored backgrounds (e.g. Discord, RustDesk, Blip) and white
    // foreground glyphs, avoiding blown-out highlights.
    float lum = dot(rgb, vec3(0.299, 0.587, 0.114));

    vec3 result;
    if (monoMode > 0.5) {
        result = vec3(lum);
    } else {
        // Contrast (0..1, default 0.5 -> 1.12x) expands or softens separation
        // around mid-gray without clipping pure black or pure white.
        float contrastFactor = mix(0.65, 1.75, clamp(contrast, 0.0, 1.0));
        float c = clamp((lum - 0.5) * contrastFactor + 0.5, 0.0, 1.0);

        // Brightness (0..1, default 0.5):
        //   0.0..0.5 -> lowers overall level and deepens midtones
        //   0.5..1.0 -> lifts midtones via gamma while keeping white capped at
        //               the exact theme color (never washing out highlights)
        float b = clamp(brightness, 0.0, 1.0);
        float gamma = b <= 0.5
            ? mix(1.35, 0.92, b * 2.0)
            : mix(0.92, 0.50, (b - 0.5) * 2.0);
        float level = b <= 0.5
            ? mix(0.55, 1.0, b * 2.0)
            : 1.0;

        float t = pow(c, gamma) * level;
        result = tintColor.rgb * t;
    }

    fragColor = vec4(result * tex.a, tex.a) * qt_Opacity;
}
