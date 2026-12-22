.pragma library

// assets/shaders/ribbon.vert's sheet(), for the one frame the software renderer paints.
function sheet(u, v, k, time) {
    var tau = 2 * Math.PI;
    var spine = 640 + 105 * Math.sin(tau * (0.50 * u - 0.034 * time) + 0.6) + 26 * Math.sin(tau * (0.95 * u - 0.064 * time) + 2.0) + 260 * (u - 0.5) * Math.sin(0.045 * time + 3.9);
    var off = 19 * Math.sin(tau * (0.85 * u - 0.059 * time) + k * 2.1);
    var r = 26 + 56 * Math.pow(Math.abs(Math.sin(Math.PI * (0.70 * u - 0.048 * time) + k * 1.15)), 1.2) + 38 * (1 - u) * (1 - u);
    var twist = k * 0.9 + 1.7 * Math.sin(tau * (0.45 * u - 0.031 * time) + k * 1.9) + 0.45 * Math.sin(tau * (1.10 * u - 0.075 * time) + k * 4.0);
    var a = twist + (v - 0.5) * 2.5;
    return {
        x: (u * 1.1 - 0.05) * 1920,
        y: spine + off + r * Math.sin(a) + 3 * Math.sin(tau * (2.0 * u - 0.136 * time) + v * 3 + k)
    };
}
