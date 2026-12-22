#version 440
layout(location = 0) in vec3 surf;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float amount;
    float sheetIndex;
    vec2 res;
};

void main()
{
    float u = surf.x;
    float v = surf.y;
    float facing = clamp(surf.z, 0.0, 1.0);
    // Fading out where the sheet turns edge-on keeps its silhouette from aliasing.
    float fresnel = pow(1.0 - facing, 2.2) * smoothstep(0.0, 0.22, facing);
    float ev = min(v, 1.0 - v);
    // The left end is wider and softer.
    float blur = 0.06 + 0.10 * (1.0 - u) * (1.0 - u);
    float soft = smoothstep(0.0, blur, ev);
    float lip = exp(-pow((ev - blur) / (blur * 0.9), 2.0));
    // The light runs along the ribbon rather than filling it evenly.
    float glint = 0.65 + 0.35 * sin(6.2831853 * (1.4 * u - 0.085 * time) + sheetIndex * 2.3);
    float alpha = (0.065 * smoothstep(0.0, 0.1, facing) + 0.62 * fresnel * glint + 0.14 * lip * glint) * soft;
    // Fine folds run along each sheet.
    alpha *= 0.82 + 0.18 * sin(v * 34.0 + 3.0 * sin(u * 5.0 - time * 0.11) + sheetIndex * 2.0);
    alpha = clamp(alpha * amount, 0.0, 0.9) * qt_Opacity;
    fragColor = vec4(vec3(0.94, 0.93, 1.0) * alpha, alpha);
}
