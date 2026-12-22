#version 440
layout(location = 0) in vec3 surf;
layout(location = 1) in vec2 place;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float amount;
    float sheetIndex;
    float evening;
    vec2 res;
    vec4 midColour;
    vec4 leftColour;
    vec4 rightColour;
};

const float TAU = 6.28318530718;

void main()
{
    float u = surf.x;
    float v = surf.y;
    float k = sheetIndex;
    float facing = clamp(surf.z, 0.0, 1.0);
    float ev = min(v, 1.0 - v);
    float soft = smoothstep(0.0, 0.14 + 0.14 * (1.0 - u) * (1.0 - u), ev);
    // Light gathers where the sheet folds over, mostly along the lower side.
    float fold = pow(1.0 - facing, 2.6) * smoothstep(0.0, 0.4, facing);
    float lower = mix(0.3, 1.0, smoothstep(-0.7, 0.6, place.x));
    float glint = pow(0.5 + 0.5 * sin(TAU * (1.2 * u - 0.075 * time) + k * 2.3), 1.5);
    // Thin bright creases that wander across the sheet and die out.
    float crease = 0.0;
    for (int j = 0; j < 2; j++) {
        float at = 0.5 + 0.36 * sin(TAU * (0.55 * u - 0.037 * time) + float(j) * 2.4 + k * 1.7);
        float d = (v - at) / (0.022 + max(fwidth(v), 0.001));
        float life = max(0.0, sin(TAU * (0.9 * u - 0.061 * time) + float(j) * 3.1 + k * 2.0));
        crease += exp(-d * d) * life * life;
    }
    float alpha = (0.1 + 0.07 * evening) * smoothstep(0.0, 0.1, facing)
        + 0.8 * fold * (0.25 + 0.75 * glint) * lower
        + 0.46 * crease * lower;
    alpha *= 0.85 + 0.15 * sin(v * 26.0 + 3.0 * sin(u * 5.0 - time * 0.11) + k * 2.0);
    alpha = clamp(alpha * soft * amount, 0.0, 0.85);
    // The ribbon is white light on the backdrop, so it takes the colour it passes over.
    float off = place.y - 0.45;
    vec3 under = mix(midColour.rgb, off < 0.0 ? leftColour.rgb : rightColour.rgb, smoothstep(0.0, 0.55, abs(off)));
    float high = max(under.r, max(under.g, under.b));
    vec3 tint = mix(vec3(0.96, 0.95, 1.0), under / max(high, 0.02), 0.15 + 0.3 * smoothstep(0.02, 0.3, high));
    tint = mix(tint, vec3(0.74, 0.76, 0.82), 0.8 * evening);
    fragColor = vec4(tint * alpha, alpha) * qt_Opacity;
}
