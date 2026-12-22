#version 440
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec3 surf;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float amount;
    float sheetIndex;
    vec2 res;
};

const float TAU = 6.28318530718;

// In the console's 1080p pixels, y down. Phase speeds near 0.068 screens a second carry the folds.
vec3 sheet(float u, float v)
{
    float k = sheetIndex;
    float spine = 640.0 + 105.0 * sin(TAU * (0.50 * u - 0.034 * time) + 0.6)
        + 26.0 * sin(TAU * (0.95 * u - 0.064 * time) + 2.0)
        + 260.0 * (u - 0.5) * sin(0.045 * time + 3.9);
    float off = 19.0 * sin(TAU * (0.85 * u - 0.059 * time) + k * 2.1);
    float r = 26.0 + 56.0 * pow(abs(sin(3.14159265 * (0.70 * u - 0.048 * time) + k * 1.15)), 1.2)
        + 38.0 * (1.0 - u) * (1.0 - u);
    float twist = k * 0.9 + 1.7 * sin(TAU * (0.45 * u - 0.031 * time) + k * 1.9)
        + 0.45 * sin(TAU * (1.10 * u - 0.075 * time) + k * 4.0);
    float a = twist + (v - 0.5) * 2.5;
    float y = spine + off + r * sin(a) + 3.0 * sin(TAU * (2.0 * u - 0.136 * time) + v * 3.0 + k);
    float z = r * cos(a) + 24.0 * sin(TAU * (1.30 * u - 0.090 * time) + v * 2.0 + k * 2.0);
    return vec3((u * 1.1 - 0.05) * 1920.0, y, z);
}

void main()
{
    float u = qt_MultiTexCoord0.x;
    float v = qt_MultiTexCoord0.y;
    vec3 p = sheet(u, v);
    vec3 du = sheet(u + 0.004, v) - p;
    vec3 dv = sheet(u, v + 0.01) - p;
    vec3 n = normalize(cross(du, dv));
    surf = vec3(u, v, abs(n.z));
    gl_Position = qt_Matrix * vec4(p.x * res.x / 1920.0, p.y * res.y / 1080.0, 0.0, 1.0);
}
