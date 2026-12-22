#version 440
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec3 surf;
layout(location = 1) out vec2 place;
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

// In the console's 1080p pixels, y down. Swing, period and speed fitted on the console's footage.
float spine(float u)
{
    return 625.0 + 122.0 * (0.62 + 0.5 * u) * sin(TAU * (0.55 * u - 0.050 * time) + 0.6)
        + 26.0 * sin(TAU * (0.45 * u - 0.090 * time) + 2.0)
        + 60.0 * (u - 0.5) * sin(0.045 * time + 3.9);
}

vec3 sheet(float u, float v)
{
    float k = sheetIndex;
    // Near 0 the three sheets gather into the knot that travels along the ribbon.
    float open = pow(abs(sin(3.14159265 * (0.75 * u - 0.050 * time) + k * 0.2 + 0.9)), 1.3);
    float off = (8.0 + 19.0 * open) * sin(TAU * (0.85 * u - 0.059 * time) + k * 2.1);
    float r = (24.0 + 60.0 * open + 16.0 * (1.0 - u) * (1.0 - u)) * (1.0 + 0.3 * evening);
    float twist = k * 0.9 + 1.7 * sin(TAU * (0.45 * u - 0.031 * time) + k * 1.9)
        + 0.45 * sin(TAU * (1.10 * u - 0.075 * time) + k * 4.0);
    float a = twist + (v - 0.5) * 2.5;
    float y = spine(u) + off + r * sin(a) + 3.0 * sin(TAU * (2.0 * u - 0.136 * time) + v * 3.0 + k);
    float z = r * cos(a) + 24.0 * open * sin(TAU * (1.30 * u - 0.090 * time) + v * 2.0 + k * 2.0);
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
    // Across the ribbon at this point, -1 above its centre line to 1 below, and across the screen.
    place = vec2(clamp((p.y - spine(u)) / 90.0, -1.0, 1.0), p.x / 1920.0);
    gl_Position = qt_Matrix * vec4(p.x * res.x / 1920.0, p.y * res.y / 1080.0, 0.0, 1.0);
}
