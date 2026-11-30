/* The page is printed on living halftone: faint paper-coloured Ben-Day dots on warm charcoal that swell near the
   pointer, drift with scroll and run hotter in loud sections. Plain WebGL, one quad. Falls back to a CSS dot pattern. */
(function () {
  const cv = document.getElementById('dots');
  const calm = document.documentElement.classList.contains('calm');
  const gl = cv && cv.getContext('webgl', { antialias: false, alpha: false, powerPreference: 'low-power' });
  if (!gl) return;
  const vs = 'attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}';
  const fs = `precision mediump float;
uniform vec2 R;uniform float T,S,H,D;uniform vec3 M;
float h(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x),f.y);}
void main(){
 float cell=13.*D;
 vec2 fc=gl_FragCoord.xy; fc.y=R.y-fc.y;
 vec2 q=fc+vec2(0.,S*D*.35);
 const float c=.9659,s=.2588;
 vec2 g=mat2(c,-s,s,c)*q;
 vec2 id=floor(g/cell);vec2 f=fract(g/cell)-.5;
 vec2 cc=mat2(c,s,-s,c)*((id+.5)*cell);
 vec2 sc=cc-vec2(0.,S*D*.35);
 float w=n(cc/(260.*D)+vec2(T*.05,-T*.03))*.75+n(cc/(90.*D)-T*.08)*.25;
 float v=smoothstep(.38,.95,w)*(.25+.75*H);
 float dm=length(sc-M.xy)/(D*230.);
 v+=M.z*.9*exp(-dm*dm*2.5);
 float edge=smoothstep(R.y*.95,R.y*.25,sc.y)*.25;
 v=clamp(v+edge*H*.4,0.,1.);
 float r=.5*sqrt(v)*1.05;
 float a=smoothstep(r,r-.09,length(f));
 float pm=M.z*exp(-dm*dm*2.5);
 vec3 ink=mix(vec3(.933,.906,.839),vec3(.722,1.,0.),pm*.55);
 vec3 col=vec3(.110,.102,.090)+(ink-vec3(.110,.102,.090))*a*(.035+.12*v);
 gl_FragColor=vec4(col,1.);
}`;
  function sh(t, src) { const o = gl.createShader(t); gl.shaderSource(o, src); gl.compileShader(o); if (!gl.getShaderParameter(o, gl.COMPILE_STATUS)) throw gl.getShaderInfoLog(o); return o; }
  let prog;
  try {
    prog = gl.createProgram();
    gl.attachShader(prog, sh(gl.VERTEX_SHADER, vs)); gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, fs)); gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw 'link';
  } catch (e) { return; }
  document.documentElement.classList.add('gl');
  gl.useProgram(prog);
  const buf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, buf);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
  const loc = gl.getAttribLocation(prog, 'p'); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
  const U = {}; ['R', 'T', 'S', 'H', 'D', 'M'].forEach(k => U[k] = gl.getUniformLocation(prog, k));
  let dpr = 1, W = 0, Hh = 0;
  function size() {
    dpr = Math.min(window.devicePixelRatio || 1, innerWidth < 800 ? 1.5 : 1.25);
    W = Math.round(innerWidth * dpr); Hh = Math.round(innerHeight * dpr);
    if (cv.width !== W || cv.height !== Hh) { cv.width = W; cv.height = Hh; gl.viewport(0, 0, W, Hh); }
  }
  size(); addEventListener('resize', size);
  const st = { mx: -999, my: -999, mz: 0, tz: 0, heat: .9, th: .9 };
  if (!calm) addEventListener('pointermove', e => { st.mx = e.clientX; st.my = e.clientY; st.tz = 1; }, { passive: true });
  addEventListener('pointerleave', () => st.tz = 0);
  window.BB_heat = v => st.th = v;
  let last = 0, t0 = performance.now(), visible = true;
  document.addEventListener('visibilitychange', () => visible = !document.hidden);
  function draw(now) {
    st.heat += (st.th - st.heat) * .06; st.mz += (st.tz - st.mz) * .08; st.tz *= .985;
    gl.uniform2f(U.R, W, Hh); gl.uniform1f(U.T, calm ? 3 : (now - t0) / 1000); gl.uniform1f(U.S, calm ? 0 : scrollY);
    gl.uniform1f(U.H, st.heat); gl.uniform1f(U.D, dpr); gl.uniform3f(U.M, st.mx * dpr, st.my * dpr, st.mz);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }
  function loop(now) {
    requestAnimationFrame(loop);
    if (!visible || now - last < 33) return;   // ~30 fps is plenty for drifting ink
    last = now; draw(now);
  }
  if (calm) { draw(0); addEventListener('resize', () => draw(0)); }
  else requestAnimationFrame(loop);
})();
