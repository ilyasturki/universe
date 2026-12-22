#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float sparkle;
    vec2 res;
    vec4 topColour;
    vec4 midColour;
    vec4 bottomColour;
    vec4 leftColour;
    vec4 rightColour;
};

const float TAU = 6.28318530718;

float hash(vec2 p)
{
    p = fract(p * vec2(123.34, 345.45));
    p += dot(p, p + 34.345);
    return fract(p.x * p.y);
}

// ribbon.vert's spine.
float spine(float x)
{
    float u = (x / 1920.0 + 0.05) / 1.1;
    return 625.0 + 122.0 * (0.62 + 0.5 * u) * sin(TAU * (0.55 * u - 0.050 * time) + 0.6)
        + 26.0 * sin(TAU * (0.45 * u - 0.090 * time) + 2.0)
        + 60.0 * (u - 0.5) * sin(0.045 * time + 3.9);
}

// One layer of flakes: each cell's dot lives a few seconds, twinkles, then is born again elsewhere.
float flakes(vec2 px, float cell, vec2 drift, float seed, float size, float blur)
{
    vec2 q = px - drift * time;
    vec2 id = floor(q / cell);
    float born = hash(id + seed);
    float life = 4.0 + 7.0 * hash(id + seed + 1.7);
    float age = time / life + born;
    vec2 gen = id + seed + floor(age) * 17.31;
    vec2 at = 0.15 + 0.7 * vec2(hash(gen + 3.1), hash(gen + 7.7));
    float d = length(q - (id + at) * cell);
    float radius = size * (0.55 + 0.9 * pow(hash(gen + 11.0), 3.0));
    float dot_ = 1.0 - smoothstep(radius * (1.0 - blur), radius + 0.7, d);
    if (dot_ <= 0.0)
        return 0.0;
    float dy = px.y - spine(px.x);
    float near = exp(-dy * dy / (dy > 0.0 ? 9000.0 : 7000.0));
    // As on the console: a cloud at the left end, a few along the ribbon, hardly any elsewhere.
    float left = exp(-px.x * px.x / 40000.0);
    float here = 0.002 + near * (0.07 + 0.75 * left);
    if (hash(gen + 19.0) > here)
        return 0.0;
    float phase = fract(age);
    float fade = smoothstep(0.0, 0.15, phase) * (1.0 - smoothstep(0.7, 1.0, phase));
    float twinkle = 0.7 + 0.3 * sin(time * (2.0 + 5.0 * hash(gen + 23.0)) + born * 40.0);
    return dot_ * fade * twinkle;
}

void main()
{
    vec2 uv = qt_TexCoord0;
    vec3 col = uv.y < 0.5
        ? mix(topColour.rgb, midColour.rgb, smoothstep(0.0, 1.0, uv.y * 2.0))
        : mix(midColour.rgb, bottomColour.rgb, smoothstep(0.0, 1.0, uv.y * 2.0 - 1.0));
    float band = sin(3.14159265 * clamp(uv.y * 0.8 + 0.1, 0.0, 1.0));
    float off = uv.x - 0.45;
    vec3 side = off < 0.0 ? leftColour.rgb : rightColour.rgb;
    col = mix(col, side, smoothstep(0.0, 0.55, abs(off)) * band);
    // The console's soft glow from above, drifting slowly.
    vec2 from = (uv - vec2(0.42 + 0.08 * sin(time * 0.02), -0.08)) * vec2(1.5, 2.4);
    col = mix(col, min(vec3(1.0), col * 1.7 + 0.015), 0.6 * exp(-dot(from, from)));
    if (sparkle > 0.0) {
        vec2 px = uv * vec2(1920.0, 1080.0);
        float s = 0.65 * flakes(px, 19.0, vec2(9.0, -4.0), 1.0, 1.7, 0.6)
            + 0.65 * flakes(px, 27.0, vec2(14.0, 6.0), 5.0, 2.0, 0.6)
            + 0.45 * flakes(px, 53.0, vec2(-6.0, -11.0), 8.0, 3.2, 0.8)
            + 0.22 * flakes(px, 131.0, vec2(12.0, 3.0), 12.0, 6.0, 0.5);
        col = mix(col, vec3(1.0), clamp(s * sparkle, 0.0, 0.85));
    }
    col += (hash(qt_TexCoord0 * res + fract(time)) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
