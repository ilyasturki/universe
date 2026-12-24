import {
    AmbientLight,
    CanvasTexture,
    Color,
    DirectionalLight,
    ExtrudeGeometry,
    Group,
    LinearMipmapLinearFilter,
    Mesh,
    MeshBasicMaterial,
    MeshStandardMaterial,
    PerspectiveCamera,
    Plane,
    PlaneGeometry,
    PointLight,
    Scene,
    ShaderMaterial,
    Shape,
    ShapeGeometry,
    SphereGeometry,
    SRGBColorSpace,
    Vector2,
    Vector3,
    WebGLRenderer,
} from 'three';
import sheet from './covers.webp?url';

const TAU = Math.PI * 2;
const CAMERA_Z = 3.6;
const CASE = { w: 0.174, h: 0.232, d: 0.02, r: 0.0085 };
const mix = (a, b, t) => a + (b - a) * t;
const wrap = (a) => a - TAU * Math.floor((a + Math.PI) / TAU);
const out = (t) => 1 - (1 - t) ** 3.2;

export function createOrbit(canvas, ORDER, day, onLost) {
    const N = ORDER.length;
    const renderer = new WebGLRenderer({ canvas, alpha: true, antialias: true, powerPreference: 'high-performance' });
    renderer.autoClear = false;
    canvas.addEventListener('webglcontextlost', onLost);
    renderer.setClearColor(0x000000, 0);
    const outside = [new Plane(new Vector3(0, 0, 1), 0)];

    const scene = new Scene();
    const camera = new PerspectiveCamera();
    camera.matrixAutoUpdate = false;

    const ambient = new AmbientLight(0xffffff, 1);
    const key = new DirectionalLight(0xffffff, 1);
    key.position.set(-1.6, 1.8, 3);
    const glow = new PointLight(0xff8a2a, 1, 0, 1.6);
    glow.position.set(0, 0.05, 0.12);
    scene.add(ambient, key, glow);

    const NOISE = `
  float hash(vec3 p){ p = fract(p*.3183099+.1); p *= 17.; return fract(p.x*p.y*p.z*(p.x+p.y+p.z)); }
  float noise(vec3 x){ vec3 i=floor(x), f=fract(x); f=f*f*(3.-2.*f);
    return mix(mix(mix(hash(i),hash(i+vec3(1,0,0)),f.x),mix(hash(i+vec3(0,1,0)),hash(i+vec3(1,1,0)),f.x),f.y),
               mix(mix(hash(i+vec3(0,0,1)),hash(i+vec3(1,0,1)),f.x),mix(hash(i+vec3(0,1,1)),hash(i+vec3(1,1,1)),f.x),f.y),f.z); }
  float fbm(vec3 p){ float a=.5,s=0.; for(int i=0;i<5;i++){ s+=a*noise(p); p=p*2.03+7.1; a*=.5; } return s; }`;

    const space = new Mesh(
        new PlaneGeometry(6, 4),
        new ShaderMaterial({
            depthWrite: false,
            uniforms: { px: { value: 0.002 }, shift: { value: new Vector2() }, reach: { value: 0 } },
            vertexShader: 'varying vec2 p; void main(){ p=position.xy; gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.); }',
            fragmentShader: `varying vec2 p; uniform float px; uniform vec2 shift; uniform float reach; ${NOISE}
      void main(){
        float d = reach>0. ? .15+max(0.,length(p-shift)-reach)*1.9 : length(p*vec2(.8,1.));
        vec3 c = mix(vec3(.27,.062,.006), vec3(.020,.008,.007), smoothstep(.13,.36,d));
        c = mix(c, vec3(.0045,.0052,.008), smoothstep(.26,.50,d));
        c *= .8+.5*fbm(vec3(p*3.,2.));
        for(int k=0;k<2;k++){
          vec2 g=p*(k==0?13.:27.), i=floor(g); float h=hash(vec3(i,float(k)+3.));
          vec2 o=vec2(hash(vec3(i,9.)),hash(vec3(i,5.)))*.7+.15;
          float s=length((fract(g)-o)/(k==0?13.:27.));
          c += step(reach>0. ? (k==0 ? .88 : 2.) : .66,h)*vec3(1.,.93,.84)*(k==0?.9:.45)*smoothstep(px*1.5,px*.3,s)*(reach>0. ? smoothstep(.34,.44,abs(p.x)) : 1.);
        }
        gl_FragColor=vec4(pow(c,vec3(1./2.2)),1.);
      }`,
        }),
    );
    space.position.z = -0.75;
    space.renderOrder = -1;

    const planet = new Mesh(
        new SphereGeometry(0.205, 96, 64),
        new ShaderMaterial({
            uniforms: { spin: { value: 0 }, close: { value: 0 } },
            vertexShader:
                'varying vec3 o,n,v; void main(){ o=normalize(position); n=normalize(mat3(modelMatrix)*normal); vec4 w=modelMatrix*vec4(position,1.); v=normalize(cameraPosition-w.xyz); gl_Position=projectionMatrix*viewMatrix*w; }',
            fragmentShader: `varying vec3 o,n,v; uniform float spin; uniform float close; ${NOISE}
      vec3 lin(vec3 c){ return pow(c,vec3(2.2)); }
      void main(){
        float c=cos(spin), s=sin(spin); vec3 q=vec3(c*o.x+s*o.z,o.y,c*o.z-s*o.x);
        float w=fbm(q*vec3(3.,9.,3.)+fbm(q*vec3(5.,14.,5.))*1.5);
        float lat=q.y+(w-.48)*.13;
        float fine=fbm(vec3(q.x*2.5,lat*34.,q.z*2.5));
        if(close>0.){ float curl=fbm(q*vec3(9.,26.,9.)+w*3.); fine=mix(fine,fbm(vec3(q.x*7.,lat*110.+curl*5.,q.z*7.)),.55); lat+=(curl-.48)*.045; }
        vec3 amber=lin(vec3(1.,.64,.283)), gold=lin(vec3(.985,.80,.27)), burnt=lin(vec3(.902,.38,0.)), rust=lin(vec3(.70,.24,0.));
        vec3 col=mix(amber,burnt,smoothstep(.5,-.75,lat));
        #define BAND(a,h) (smoothstep(h+.025,h-.025,abs(lat-(a))))
        col=mix(col,gold,BAND(.62,.065)*.95);
        col=mix(col,burnt,BAND(.36,.06)*.9);
        col=mix(col,gold,BAND(.13,.085)*.95);
        col=mix(col,rust,BAND(-.13,.05)*.85);
        col=mix(col,gold,BAND(-.33,.045)*.75);
        col=mix(col,rust,BAND(-.62,.12)*.7);
        col*=.72+.6*fine;
        float l=dot(n,normalize(vec3(-.42,.62,.75)));
        float lit=smoothstep(-.18,.95,l);
        col*=mix(vec3(.05,.012,.006),vec3(1.2),lit);
        float rim=pow(1.-max(dot(n,v),0.),3.2);
        col+=vec3(1.,.42,.10)*rim*(.12+.85*lit);
        gl_FragColor=vec4(pow(col,vec3(1./2.2)),1.);
      }`,
        }),
    );
    planet.position.set(0, 0.035, -0.08);
    planet.rotation.set(0.3, 0, -0.1);

    function rounded(w, h, r) {
        const s = new Shape();
        const x = -w / 2,
            y = -h / 2;
        s.moveTo(x + r, y);
        s.lineTo(x + w - r, y).absarc(x + w - r, y + r, r, -Math.PI / 2, 0);
        s.lineTo(x + w, y + h - r).absarc(x + w - r, y + h - r, r, 0, Math.PI / 2);
        s.lineTo(x + r, y + h).absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
        s.lineTo(x, y + r).absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5);
        return s;
    }

    const bodyShape = rounded(CASE.w, CASE.h, CASE.r);
    const bodyGeometry = new ExtrudeGeometry(bodyShape, { depth: CASE.d, bevelSize: 0.0015, bevelThickness: 0.0015, bevelSegments: 2, curveSegments: 8 });
    bodyGeometry.translate(0, 0, -CASE.d / 2);
    const inset = 0.0035;
    const coverGeometry = new ShapeGeometry(rounded(CASE.w - inset, CASE.h - inset, CASE.r - inset / 2), 8);
    const at = coverGeometry.attributes.position;
    for (let i = 0; i < at.count; i++) coverGeometry.attributes.uv.setXY(i, at.getX(i) / CASE.w + 0.5, at.getY(i) / CASE.h + 0.5);
    const outer = rounded(CASE.w + 0.0215, CASE.h + 0.0215, CASE.r + 0.0108);
    outer.holes.push(rounded(CASE.w + 0.0135, CASE.h + 0.0135, CASE.r + 0.0068));
    const ringGeometry = new ShapeGeometry(outer, 10);

    // The bright line where a case crosses the TV's glass.
    function crossing(material) {
        material.onBeforeCompile = (shader) => {
            shader.vertexShader = shader.vertexShader
                .replace('#include <common>', '#include <common>\nvarying float vWorldZ;')
                .replace('#include <project_vertex>', '#include <project_vertex>\nvWorldZ=(modelMatrix*vec4(transformed,1.)).z;');
            shader.fragmentShader = shader.fragmentShader.replace('#include <common>', '#include <common>\nvarying float vWorldZ;').replace(
                '#include <opaque_fragment>',
                `float px=abs(vWorldZ)/max(fwidth(vWorldZ),1e-6);
        if(vWorldZ<0.) outgoingLight*=vec3(.62,.46,.36);
        outgoingLight+=vec3(1.,.62,.28)*(1.6*exp(-px/1.1)+.22*exp(-px/7.));
        #include <opaque_fragment>`,
            );
        };
        return material;
    }

    const shadowGeometry = new PlaneGeometry(CASE.w * 2.2, CASE.h * 2.2);
    const shadowMaterial = () =>
        new ShaderMaterial({
            transparent: true,
            depthWrite: false,
            uniforms: { strength: { value: 0 } },
            vertexShader: 'varying vec2 p; void main(){ p=position.xy; gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.); }',
            fragmentShader: `varying vec2 p; uniform float strength;
    void main(){
      vec2 q=abs(p)-vec2(${CASE.w / 2 - 0.02},${CASE.h / 2 - 0.02});
      float d=length(max(q,0.));
      float a=1.-smoothstep(0.,.11,d);
      gl_FragColor=vec4(.04,.02,.01,a*a*strength);
    }`,
        });

    const cases = ORDER.map((cell, i) => {
        const group = new Group();
        const cover = crossing(new MeshStandardMaterial({ roughness: 0.42, metalness: 0 }));
        const body = crossing(new MeshStandardMaterial({ color: 0x17181d, roughness: 0.38 }));
        const face = new Mesh(coverGeometry, cover);
        face.position.z = CASE.d / 2 + 0.0022;
        const ring = new Mesh(ringGeometry, new MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0 }));
        ring.position.z = face.position.z;
        const shadow = new Mesh(shadowGeometry, shadowMaterial());
        shadow.position.set(0.02, -0.035, -0.05);
        group.add(new Mesh(bodyGeometry, body), face, ring, shadow);
        scene.add(group);
        return { group, cover, ring, shadow, cell, i };
    });
    scene.add(space, planet);

    function place(item, angle, q, slot) {
        const c = Math.cos(angle),
            s = Math.sin(angle);
        const near = Math.max(0, c);
        item.group.position.set(s * (0.43 - 0.06 * c) * spread, lift - 0.07 - 0.185 * c + 0.03 * s, 0.41 + 0.58 * c);
        item.group.rotation.set(-0.05 * c, s * 0.55, -0.05 * s);
        const focus = near ** 14;
        item.group.scale.setScalar(1 + 0.1 * focus - 0.5 * Math.max(0, -c) ** 12);
        item.ring.material.opacity = focus;
        item.shadow.material.uniforms.strength.value = (1 - q) * 0.55 * Math.min(1, Math.max(0, (item.group.position.z - 0.1) / 0.4));
        if (!q) return;
        const { position: p, rotation: r, scale } = item.group;
        const arc = Math.sin(q * Math.PI) * 0.22;
        p.set(mix(p.x, slot.x, q), mix(p.y, slot.y, q) + arc * 0.3, mix(p.z, 0.016, q) + arc);
        r.set(r.x * (1 - q), r.y * (1 - q) + Math.sin(q * Math.PI) * 0.5, r.z * (1 - q));
        scale.setScalar(mix(scale.x, slot.w / CASE.w, q));
        item.ring.material.opacity *= 1 - q;
    }

    let spread = 1;
    let lift = 0;
    let size = '';

    function draw({ view, tv, phase, intro, flight, slots, solo, horizon }) {
        const next = `${view.w}x${view.h}`;
        if (next !== size) {
            size = next;
            renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
            renderer.setSize(view.w, view.h, false);
        }
        const unit = tv.w;
        const tall = view.w < 600;
        spread = tall ? 0.87 : 1;
        lift = tall ? 0.05 : 0.045;
        const cx = tv.x + tv.w / 2,
            cy = tv.y + tv.h / 2;
        const eyeY = 0.06,
            near = 0.5,
            k = near / CAMERA_Z;
        camera.position.set(0, eyeY, CAMERA_Z);
        camera.updateMatrix();
        camera.updateMatrixWorld(true);
        camera.projectionMatrix.makePerspective(
            (-cx / unit) * k,
            ((view.w - cx) / unit) * k,
            (cy / unit - eyeY) * k,
            (-(view.h - cy) / unit - eyeY) * k,
            near,
            12,
        );
        camera.projectionMatrixInverse.copy(camera.projectionMatrix).invert();
        space.material.uniforms.px.value = 1.3 / unit;

        const lead = out(intro) * TAU;
        for (const item of cases) {
            const rest = wrap(((item.i - phase) * TAU) / N);
            const travelled = Math.max(0, lead - Math.PI + rest);
            item.group.visible = !solo && (intro >= 1 || travelled > 0);
            const late = (item.i / (N - 1)) * 0.3;
            const f = Math.min(1, Math.max(0, (flight - late) / 0.7));
            place(item, intro >= 1 ? rest : travelled - Math.PI, f * f * (3 - 2 * f), slots[item.i]);
        }
        const R = tall ? 0.72 : 0.66,
            top = solo ? horizon : 0;
        planet.position.x = 0;
        planet.position.z = solo ? -0.08 : -0.08 - flight * 0.5;
        planet.visible = true;
        planet.position.y = solo ? top - R : tall ? 0.035 : 0.05;
        planet.rotation.set(solo ? -0.62 : 0.3, 0, solo ? -0.16 : -0.1);
        planet.material.uniforms.close.value = solo ? 1 : 0;
        planet.scale.setScalar(solo ? R / 0.205 : 1 + flight * 0.5);
        space.material.uniforms.reach.value = solo ? R * 1.2 : 0;
        space.material.uniforms.shift.value.set(0, solo ? eyeY + (top - R - eyeY) * 1.2 : 0);
        planet.material.uniforms.spin.value = 0.6 + phase * 0.35 + out(intro) * 1.6;
        renderer.setScissorTest(false);
        renderer.clear();
        space.visible = true;
        renderer.clippingPlanes = [];
        renderer.setScissor(tv.x, view.h - tv.y - tv.h, tv.w, tv.h);
        renderer.setScissorTest(true);
        renderer.render(scene, camera);
        renderer.setScissorTest(false);
        space.visible = planet.visible = false;
        if (solo) return;
        renderer.clippingPlanes = outside;
        renderer.render(scene, camera);
    }

    function light() {
        const d = day.matches;
        ambient.color = new Color(d ? 0xfff6ea : 0xffe2c6);
        ambient.intensity = d ? 1.75 : 1.35;
        key.color = new Color(d ? 0xffffff : 0xffe6cf);
        key.intensity = d ? 1.9 : 2.0;
        glow.intensity = d ? 0.25 : 0.6;
    }

    async function load() {
        const image = new Image();
        image.src = sheet;
        await image.decode();
        for (const item of cases) {
            const cut = document.createElement('canvas');
            cut.width = 384;
            cut.height = 512;
            cut.getContext('2d').drawImage(image, (item.cell % 4) * 384 + 3, Math.floor(item.cell / 4) * 512 + 3, 378, 506, 0, 0, 384, 512);
            const map = new CanvasTexture(cut);
            map.colorSpace = SRGBColorSpace;
            map.minFilter = LinearMipmapLinearFilter;
            map.anisotropy = 8;
            item.cover.map = map;
            item.cover.needsUpdate = true;
        }
        light();
    }
    return { draw, light, load };
}
