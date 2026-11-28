#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    float radius;
    float line;
    float gap;
    float halo;
    float phase;
    vec4 c0;
    vec4 c1;
    vec4 c2;
    vec4 c3;
    vec4 c4;
    vec4 c5;
    vec4 inner;
};

const float TAU = 6.2831853;

// Position along the perimeter in [0,1), uniform speed along the edges, clockwise from the top-left corner
float perimeter(vec2 q) {
    vec2 a = abs(q);
    if (a.x >= a.y) {
        return q.x > 0.0 ? 0.25 + (q.y + 1.0) * 0.125 : 0.75 + (1.0 - q.y) * 0.125;
    }
    return q.y > 0.0 ? 0.5 + (1.0 - q.x) * 0.125 : (q.x + 1.0) * 0.125;
}

vec4 blend(vec4 a, vec4 b, float from, float to, float t) {
    return mix(a, b, smoothstep(from, to, t));
}

// A heavy blue arc over ~40% of the ring, then cyan, periwinkle, lavender and pink on the pale side.
vec4 palette(float t) {
    t = fract(t);
    if (t < 0.14) return blend(c0, c1, 0.0, 0.14, t);
    if (t < 0.30) return blend(c1, c2, 0.14, 0.30, t);
    if (t < 0.46) return blend(c2, c3, 0.30, 0.46, t);
    if (t < 0.60) return blend(c3, c4, 0.46, 0.60, t);
    if (t < 0.74) return blend(c4, c5, 0.60, 0.74, t);
    if (t < 0.86) return blend(c5, c0, 0.74, 0.86, t);
    return c0;
}

void main() {
    vec2 hs = size * 0.5 - vec2(halo);
    vec2 p = qt_TexCoord0 * size - size * 0.5;
    vec2 d2 = abs(p) - (hs - vec2(radius));
    float d = length(max(d2, 0.0)) + min(max(d2.x, d2.y), 0.0) - radius;
    float aa = 0.8;
    float outer = 1.0 - smoothstep(-aa, aa, d);
    float lineIn = 1.0 - smoothstep(-aa, aa, d + line);
    float gapIn = 1.0 - smoothstep(-aa, aa, d + line + gap);
    // The shimmer: the warp crosses the pattern once a quarter turn, 1.6 s as on the console.
    float x = perimeter(p / hs);
    float t = x - phase + 0.055 * sin(TAU * (2.0 * x + 2.0 * phase));
    vec4 tint = palette(t);
    float glow = halo > 0.0 ? 0.4 * pow(1.0 - clamp(d / halo, 0.0, 1.0), 2.0) * (1.0 - outer) : 0.0;
    vec4 band = tint * (outer - lineIn + glow);
    vec4 white = inner * (lineIn - gapIn);
    fragColor = (band + white) * qt_Opacity;
}
