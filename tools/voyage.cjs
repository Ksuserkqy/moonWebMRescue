// Original Canvas animation for demonstrating where a moving subject disappears.
// All positions are in a 960 × 540 drawing space. No images, fonts or audio.
module.exports = function installVoyage() {
  const { sin, cos, abs, exp, PI } = Math;
  const landscape = new OffscreenCanvas(960, 540);
  const c = landscape.getContext("2d");
  let seed = 71;
  function rng() {
    seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
    return seed / 4294967296;
  }
  function polygon(pen, color, points) {
    pen.fillStyle = color;
    pen.beginPath();
    for (const [x, y] of points) pen.lineTo(x, y);
    pen.closePath();
    pen.fill();
  }
  function gradient(y0, y1, colors) {
    const fill = c.createLinearGradient(0, y0, 0, y1);
    colors.forEach((color, i) => fill.addColorStop(i / (colors.length - 1), color));
    return fill;
  }
  const horizon = 337;
  const sun = 622;
  c.fillStyle = gradient(0, horizon, ["#3d8299", "#ff9d75", "#ffcc81", "#ffe8ac"]);
  c.fillRect(0, 0, 960, 540);
  c.fillStyle = "#fff1b8";
  c.beginPath();
  c.arc(sun, 169, 86, 0, PI * 2);
  c.fill();
  for (let i = 0; i < 125; i++) {
    const x = rng() * 1150 - 200;
    const y = 33 + rng() * 217;
    const width = 16 + rng() ** 4 * 250;
    polygon(c, i % 2 ? "#ffeac22c" : "#fff5ca35",
      [[x, y], [x + width * .7, y - rng() * 4], [x + width, y + 1]]);
  }

  // Recursively subdivide ridgelines, then shade the sun-facing slopes.
  function ridge(points, color, light, roughness) {
    const trace = [];
    function edge(x, y, u, v) {
      if (u - x < 3) { trace.push([x, y]); return; }
      const h = (u + x) / 2;
      const k = (y + v) / 2 + (rng() - .5) * (u - x) ** .72 * roughness;
      edge(x, y, h, k);
      edge(h, k, u, v);
    }
    for (let i = 1; i < points.length; i++) edge(...points[i - 1], ...points[i]);
    trace.push(points.at(-1));
    polygon(c, color, [...trace, [960, horizon + 2], [0, horizon + 2]]);
    if (!light) return;
    c.save();
    c.clip();
    for (let i = 0; i < trace.length - 2;) {
      const end = Math.min(trace.length - 1, i + 3 + Math.floor(rng() * 12));
      const [x, y] = trace[i];
      const [u, v] = trace[end];
      if ((v - y) * (sun - x) > 0) {
        const slope = Math.sign(sun - x);
        const drop = (horizon - y) * (.22 + rng() * .54);
        const dx = slope * drop * .43;
        c.globalAlpha = .4 + rng() * .55;
        polygon(c, light, [...trace.slice(i, end + 1), [u + dx, v + drop],
          [x + dx * .46, y + drop * .54], [x + dx * .42, y + drop * .8]]);
      }
      i = end;
    }
    c.restore();
  }
  ridge([[0,191],[80,205],[188,177],[238,190],[325,119],[362,170],[421,147],
    [468,182],[485,177],[547,238],[638,267],[718,204],[765,217],[836,141],
    [880,196],[960,166]], "#c6756a", "#ffcf95bb", .75);
  ridge([[0,190],[132,244],[230,165],[273,211],[317,209],[433,265],[528,257],
    [613,298],[707,266],[806,232],[884,172],[960,158]], "#785b72", "#f6a7878c", .65);
  ridge([[0,166],[78,227],[173,221],[239,250],[305,253],[349,286],[418,297],
    [504,321],[618,332],[718,292],[811,265],[900,229],[960,202]],
    gradient(190,340,["#314f66","#617987"]), null, .5);
  ridge([[0,200],[111,258],[180,281],[268,305],[357,326],[500,341],[660,342],
    [845,285],[960,235]], "#244c5c", null, .34);

  function pine(x, y, h, color) {
    c.fillStyle = color;
    c.fillRect(x - h * .009, y - h * .82, Math.max(h * .018, 1), h * .82);
    polygon(c, color, [[x, y-h], [x-.028*h, y-h*.81], [x+.028*h, y-h*.81]]);
    for (let i = 0; i < 11; i++) {
      const dy = h * (.1 + i * .077);
      const w = (dy + .1*h) * (.12 + rng() * .12);
      polygon(c, color, [[x, y-h + dy*.56], [x-w, y-h + dy],
        [x, y-h + dy*.87], [x+w, y-h + dy*(1 + .1*rng())]]);
    }
  }
  for (let i = 0; i < 430; i++) {
    const x = rng() * 960;
    const k = Math.max(0, abs(x - 490) - 245);
    const y = 347 - k * .26;
    pine(x, y, 5 + rng() * k * .26, "#143d4d");
  }
  c.fillStyle = gradient(horizon, 540, ["#ffe3a4","#f9ab77","#34748a","#143d52"]);
  c.fillRect(0, horizon, 960, 204);
  // Broken reflections sample the actual mountains above the water line.
  for (let y = 0; y < 203; y++) {
    c.globalAlpha = .6 * exp(-y / 108);
    c.drawImage(landscape, 0, horizon-1-y, 960, 1, (rng()-.5)*(3+y*.5), horizon+y, 960, 1);
  }
  c.globalAlpha = 1;
  const streaks = Array.from({length: 760}, () => [rng()*960, rng()**2*201, rng(), rng()*6]);
  for (let i = 0; i < 64; i++) {
    const x = rng() * 128;
    pine(x, 558, 26 + (135-x) * (.38 + 1.05 * rng()**3), "#102e3d");
  }
  for (let i = 0; i < 65; i++) {
    const x = 800 + rng() * 165;
    pine(x, 558, 24 + (x-800) * (.33 + .88 * rng()**3), "#102e3d");
  }
  globalThis.drawVoyage = (ctx, i) => {
    const t = i / 15;
    ctx.drawImage(landscape, 0, 0);
    for (const [u, depth, r, phase] of streaks) {
      const x = u + (4+depth/20)*sin(t+phase);
      if (x < 125 || x > 810) continue;
      const y = horizon + depth + sin(t * 2 + phase);
      const glow = abs(x - sun) < 6 + r * (32 + depth * .25);
      ctx.fillStyle = glow ? "#ffeb9ec7" : r > .65 ? "#fff9cd50" : "#12485b33";
      ctx.fillRect(x, y, (r + .15)*(16 + depth*.14), glow ? 2.4 : 1.3);
    }
    // A dinghy at constant horizontal speed with gentle bob and roll.
    ctx.save();
    ctx.translate(204 + 66*t, 423 + 1.7*sin(3*t));
    ctx.rotate(.035*sin(2.6*t));
    polygon(ctx,"#fff3bcaa",[[22,0],[-145,8],[-34,1]]);
    polygon(ctx,"#102d3f",[[-43,-10],[49,-11],[32,1],[-30,1]]);
    ctx.fillStyle="#173543";
    ctx.fillRect(-1,-111,2,105);
    ctx.fillStyle = "#fff5cd";
    ctx.beginPath();
    ctx.moveTo(-4, -108);
    ctx.quadraticCurveTo(-28, -79, -54, -19);
    ctx.lineTo(-6, -17);
    ctx.fill();
    ctx.fillStyle = "#ff653b";
    ctx.beginPath();
    ctx.moveTo(4, -93);
    ctx.quadraticCurveTo(35, -55, 44, -20);
    ctx.lineTo(5, -16);
    ctx.fill();
    polygon(ctx,"#e6462b",[[0,-111],[-21,-105],[0,-101]]);
    for (let j=0;j<20;j++) {
      ctx.fillStyle=j%3 ? "#ffe29460" : "#ff836451";
      ctx.fillRect(-28 + 9*sin(j*3 + t*2) + j, 3+j*3, (20-j)*2, 1.4);
    }
    ctx.restore();
    for (let j = 0; j < 6; j++) {
      const x = 230 + t * 49 - j * 32;
      const y = 85 + abs(j-2) * 11 + 8*sin(j*2+t);
      const h = 5*cos(t * 5.5 + j);
      ctx.strokeStyle = "#2a3e4d";
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(x-9, y-h);
      ctx.quadraticCurveTo(x-4, y-h-1, x, y);
      ctx.quadraticCurveTo(x+4, y-h-2, x+9, y-h);
      ctx.stroke();
    }
  };
};
