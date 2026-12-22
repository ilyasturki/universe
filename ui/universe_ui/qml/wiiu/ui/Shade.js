// Canvas's shadowBlur convolves on the CPU for seconds at 4K: a soft edge is a few faint strokes instead.
function cast(c, path, ink, blur, dx, dy) {
    c.save();
    c.translate(dx, dy);
    c.lineJoin = "round";
    c.fillStyle = c.strokeStyle = ink;
    for (var k = 1; k <= 12; k++) {
        c.lineWidth = blur * k / 12;
        path();
        c.stroke();
    }
    path();
    c.fill();
    c.restore();
}
