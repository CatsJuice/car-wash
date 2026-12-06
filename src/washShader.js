// Injects the dirt / foam / water / chemical layers into three's physical material.
// State lives in two 3D textures wrapped around the car (see wash.js for the channel layout).
import * as THREE from 'three';

export const washUniforms = {
  uWash: { value: null },
  uWash2: { value: null },
  uWash3: { value: null },
  uWashMin: { value: new THREE.Vector3() },
  uWashInv: { value: new THREE.Vector3(1, 1, 1) },
  uTime: { value: 0 },
  uWashSize: { value: new THREE.Vector3(1, 1, 1) },
  // where the pressure washer is landing right now: a line (the fan's footprint) and how hard
  uJetA: { value: new THREE.Vector3() },
  uJetB: { value: new THREE.Vector3() },
  uJet: { value: 0 },
};

// A wipe leaves streaks along the stroke. The voxels only remember which of these 13 axes the streaks
// lie across (the stroke direction turned 90 degrees on the panel), so the pattern stays put when
// neighbouring voxels disagree a little.
export const WDIRS = [];
for (let z = -1; z <= 1; z++) for (let y = -1; y <= 1; y++) for (let x = -1; x <= 1; x++) {
  if (z < 0 || (z === 0 && (y < 0 || (y === 0 && x <= 0)))) continue;
  const l = Math.hypot(x, y, z); WDIRS.push([x / l, y / l, z / l]);
}
export const WIPE_STEP = 18;   // stored as (index + 1) * WIPE_STEP in tex2.a

const PARS = /* glsl */ `
precision highp sampler3D;
uniform sampler3D uWash;
uniform sampler3D uWash2;
uniform sampler3D uWash3;
uniform vec3 uWashMin;
uniform vec3 uWashInv;
uniform float uTime;
uniform vec3 uWashSize;
uniform vec3 uJetA;
uniform vec3 uJetB;
uniform float uJet;
varying vec3 vWashPos;
const vec3 WDIR[13] = vec3[13](${WDIRS.map((d) => `vec3(${d.map((v) => v.toFixed(5)).join(',')})`).join(',')});
float wh13(vec3 p){ p=fract(p*.1031); p+=dot(p,p.zyx+31.32); return fract((p.x+p.y)*p.z); }
vec3 wh33(vec3 p){ p=fract(p*vec3(.1031,.1030,.0973)); p+=dot(p,p.yxz+33.33); return fract((p.xxy+p.yxx)*p.zyx); }
float wnoise(vec3 p){ vec3 i=floor(p), f=fract(p); f=f*f*(3.-2.*f);
  return mix(mix(mix(wh13(i),wh13(i+vec3(1,0,0)),f.x), mix(wh13(i+vec3(0,1,0)),wh13(i+vec3(1,1,0)),f.x),f.y),
             mix(mix(wh13(i+vec3(0,0,1)),wh13(i+vec3(1,0,1)),f.x), mix(wh13(i+vec3(0,1,1)),wh13(i+vec3(1,1,1)),f.x),f.y),f.z); }
float wfbm(vec3 p){ return .5*wnoise(p)+.3*wnoise(p*2.03+7.)+.2*wnoise(p*4.1+13.); }
vec4 wworley(vec3 p){ vec3 i=floor(p), f=fract(p); float md=9.; vec3 mo=vec3(0.); float id=0.;
  for(int x=-1;x<=1;x++) for(int y=-1;y<=1;y++) for(int z=-1;z<=1;z++){
    vec3 g=vec3(float(x),float(y),float(z)); vec3 r=wh33(i+g); vec3 o=g+r-f; float d=dot(o,o);
    if(d<md){ md=d; mo=o; id=fract(r.x*7.31+r.y*3.17); } }
  return vec4(mo,id); }
// normalize() of a zero vector is NaN on NVIDIA (degenerate derivatives at grazing angles / far away);
// one NaN pixel gets smeared into big black blocks by the bloom mip chain.
vec3 wSafeN(vec3 v, vec3 fb){ float l2=dot(v,v); return l2>1e-20 ? v*inversesqrt(l2) : fb; }
vec3 wPerturb(vec3 sp, vec3 sn, float h){
  vec3 sx=dFdx(sp), sy=dFdy(sp); vec2 dh=vec2(dFdx(h),dFdy(h));
  vec3 r1=cross(sy,sn), r2=cross(sn,sx); float det=dot(sx,r1);
  vec3 g=sign(det)*(dh.x*r1+dh.y*r2); return wSafeN(abs(det)*sn-g, sn); }
`;

const SAMPLE = /* glsl */ `
vec3 wP = vWashPos;
vec3 wUvw = (wP-uWashMin)*uWashInv;
vec4 wS = texture(uWash, wUvw);
vec4 wT = texture(uWash2, wUvw);
vec3 wTint = texture(uWash3, wUvw).rgb;   // foam colour
float wDirtV=wS.r, wFoamV=wS.g, wWetV=wS.b, wChemV=wS.a, wIronV=wT.r, wRedV=wT.g, wGrimeV=wT.b;
vec3 wNg = wSafeN(cross(dFdx(wP), dFdy(wP)), vec3(0.,1.,0.));
float wSteep = sqrt(max(0., 1.-wNg.y*wNg.y));
float wDetail = 1. - smoothstep(0.0025, 0.008, length(fwidth(wP)));
float wN1=wfbm(wP*vec3(9.,3.5,9.)), wN2=wnoise(wP*48.);
// ---- dirt. On paint and glass the one channel carries two layers: up to ~0.6 a dry film of road dust,
// above that caked mud thrown up by the wheels. Rims and tyres just get grime.
float wDust=0., wMud=0., wMudH=0., wMudTone=0., wPoo=0., wPooCore=0.;
#if WASH_KIND < 2
  wDust = smoothstep(0.3, 0.95, min(wDirtV,0.6)/0.6 * (0.85+0.3*wN1));   // what a pre-wash leaves (~0.24) is barely a haze
  if(wDust>0.02){
    // the dust has been rained on and dried: every drop left a pale ring with a cleaner middle, and on
    // the upright panels the water ran down through it in narrow tracks
    vec4 ds = wworley(wP*105.); float dd = length(ds.xyz), dr = 0.2+0.32*ds.w; float dk = step(0.5, fract(ds.w*13.7));
    float ring = smoothstep(dr*0.55, dr*0.9, dd)*(1.-smoothstep(dr*0.9, dr*1.15, dd))*dk;
    float inside = (1.-smoothstep(dr*0.5, dr*0.85, dd))*dk;
    float trk = smoothstep(0.7,0.76, wnoise(vec3(wP.x*85., wP.y*1.1, wP.z*85.))) * smoothstep(0.5,0.9,wSteep) * (0.5+0.5*wnoise(wP*vec3(8.,3.,8.)));
    float crust = wnoise(wP*140.)*0.5 + wnoise(wP*300.+3.)*0.5;                 // gritty speckle
    wDust = clamp(wDust*(0.9 + 0.35*ring - 0.25*inside + 0.3*(crust-0.5)) * (1.-0.5*trk), 0., 1.);
  }
  // bird droppings: baked-on white splats with a dark core, mostly on what faces the sky; on a slope they have run
  if(wDirtV>0.13){
    vec3 bp = wP*7.5; vec3 bi = floor(bp), bf = fract(bp); float bbest = 9.; vec3 bo = vec3(0.); float bid = 1.;
    for(int x=-1;x<=1;x++) for(int y=-1;y<=1;y++) for(int z=-1;z<=1;z++){
      vec3 g=vec3(float(x),float(y),float(z)); vec3 r=wh33(bi+g+17.); vec3 o=g+r-bf; float d=dot(o,o);
      if(d<bbest){ bbest=d; bo=o; bid=fract(r.x*5.71+r.z*9.13); } }
    if(bid < 0.07 + 0.3*clamp(wNg.y+0.15, 0., 1.)){
      vec3 q = -bo/7.5;                                                        // metres from the middle of the splat
      float rr = 0.008 + 0.02*fract(bid*37.)*fract(bid*37.);
      float run = wSteep*step(q.y, 0.);                                         // the tail hangs below it
      float w = length(q.xz)*(1.+run*1.5*min(1., -q.y/0.05)), l = q.y/(1.+run*(2.+5.*fract(bid*91.)));
      float edge = (wnoise(wP*260.)-0.5)*0.5 + (wnoise(wP*90.)-0.5)*0.6;
      float dq = mix(length(q), length(vec2(w, l)), step(0.3, wSteep))/rr * (1.+edge);
      // a few satellite spatters around it
      vec4 sp = wworley(wP*95.); float sat = (1.-smoothstep(0.12,0.2,length(sp.xyz)))*step(sp.w,0.3)*(1.-smoothstep(1.2,3.2,length(q)/rr));
      float on = smoothstep(0.13,0.22,wDirtV);
      wPoo = max(1.-smoothstep(0.75,1.,dq), sat)*on;
      wPooCore = (1.-smoothstep(0.15,0.55,dq + (wnoise(wP*170.)-0.5)*0.5))*on;
    }
  }
  float wMudV = clamp((wDirtV-0.56)/0.4, 0., 1.);
  if(wMudV>0.01){
    wMudTone = wfbm(wP*vec3(21.,15.,21.)+3.1);                      // blotches
    // spatters at the fringe: two sizes, each drop its own radius, thinning out as the mud does
    vec4 ms = wworley(wP*61.); float r1 = 0.1+0.34*fract(ms.w*7.31);
    vec4 mb = wworley(wP*19.+4.7); float r2 = 0.14+0.3*fract(mb.w*5.17);
    float spk = (1.-smoothstep(r1*0.6, r1, length(ms.xyz))) * step(ms.w, wMudV*0.75)
              + (1.-smoothstep(r2*0.6, r2, length(mb.xyz))) * step(mb.w, wMudV*0.55);
    spk = min(spk, 1.);
    float cov = wMudV*(0.45+1.1*wMudTone) + spk*(0.3+0.5*wMudV);
    wMud = smoothstep(0.36, 0.5, cov);
    wMudH = wMud*(0.5 + 0.9*wMudTone + 0.35*wN2 + 0.5*spk);
  }
  float wDirt = max(max(wDust, wMud), wPoo);
#else
  float wDirt = smoothstep(0.08,0.85, wDirtV*(0.7+0.6*wN1)) * (0.8+0.2*wN2);
  wDust = wDirt;
#endif

// ---- foam: snow foam off a lance. Fresh it is a matt, warm-white coat with a fine orange-peel stipple; on
// upright panels it sags into wrinkles and runs in narrow vertical lines. It is only opaque where it is
// thick: as it thins it turns to a milky film the paint shows through, then tears into ragged vertical
// patches. Where a mitt went through it, what is left lies in combed streaks along the stroke.
float wFoam=0., wFoamH=0., wFoamShade=1., wFoamBody=0., wFoamAO=0., wFoamOp=1.;
if(wFoamV>0.006){
  vec3 wj = vec3(wnoise(wP*70.), wnoise(wP*70.+19.), wnoise(wP*70.+41.))-0.5;
  // the wipe axis comes from the nearest voxel; jittering the lookup hides the grid
  int wk = int(texelFetch(uWash2, ivec3(clamp(wUvw*uWashSize + wj*1.6, vec3(0.), uWashSize-1.)), 0).a*255./${WIPE_STEP}. + 0.5);
  float billow = wfbm(wP*vec3(5.,3.2,5.) + vec3(0., uTime*0.05, 0.));          // slow, broad swells
  // The skin of the lather slides downhill with the lather itself. Two copies of every pattern are dragged
  // along the slope half a cycle apart and cross-faded, so it keeps moving without ever smearing out.
  vec3 gdir = vec3(0.,-1.,0.) + wNg*wNg.y;                                      // gravity along the surface (length = steepness)
  float fsp = 0.02*smoothstep(0.26,0.75,wFoamV);                                // thick lather runs, a thin coat has stopped
  float ph1 = fract(uTime*0.2), ph2 = fract(uTime*0.2+0.5), fw1 = 1.-abs(ph1*2.-1.);
  vec3 q1 = wP - gdir*fsp*5.*(ph1-0.5), q2 = wP - gdir*fsp*5.*(ph2-0.5);
  float lump = mix(wnoise(q2*29.), wnoise(q1*29.), fw1);                        // fist-sized clumps
  float col = wnoise(vec3(wP.x*36., wP.y*2.4, wP.z*36.));                       // columns it runs down in
  float thin = 1.-smoothstep(0.1,0.42,wFoamV);
  float pin = wnoise(vec3(wP.x*125., wP.y*3.5, wP.z*125.)+5.);                  // the fine lines inside those
  float tear = mix(wfbm(q2*vec3(15.,5.5,15.)+3.), wfbm(q1*vec3(15.,5.5,15.)+3.), fw1);                                   // ragged patches it tears into
  float th = wFoamV*1.7 + (billow-0.5)*0.3
           + ((col-0.5)*0.7 + (pin-0.5)*0.45 + (tear-0.5)*0.5)*(0.1+0.9*wSteep)*thin + (tear-0.5)*0.22*thin;
  float cov = smoothstep(0.27, 0.36+0.2*wSteep*thin, th);                      // on a slope the film thins out gradually
  wFoamOp = mix(0.32, 1., smoothstep(0.3,0.85,th));
  float dome = 0.;
  if(wk>0 && wk<14){
    // what a mitt leaves: not lines but a thin soapy smear - a milky film with soft streaks along the
    // stroke, and here and there a cluster of small suds it did not pick up
    vec3 wm = WDIR[wk-1]; float across = dot(wP, wm);
    float s1 = wnoise(vec3(across*38., 0., 0.) + wP*3.5);
    float s2 = wnoise(vec3(across*120., 5., 0.) + wP*6.);
    float smear = smoothstep(0.3, 0.85, s1*0.65 + s2*0.35 + wFoamV*1.5 - 0.22);
    vec4 sk = wworley(wP*120.); float sr = 0.3+0.3*sk.w;
    float suds = (1.-smoothstep(sr*0.6, sr, length(sk.xyz))) * step(sk.w, 0.1+wFoamV*0.8) * smoothstep(0.45,0.7,wnoise(wP*9.+across*4.));
    float full = smoothstep(0.34, 0.6, wFoamV);                                  // still thick: it is simply foam
    cov = max(max(smear, suds), mix(0., cov, full));
    wFoamOp = mix(max(0.2+0.22*s1, suds*0.9), wFoamOp, full);
    dome = suds*0.5;
  } else if(wFoamV<0.45){
    // thinning foam does not fade, it breaks into separate blobs
    vec4 fk = wworley(wP*(wFoamV<0.14 ? 150. : 64.) + wj*0.5); float fd = length(fk.xyz);
    float fr = 0.78*smoothstep(fk.w*0.3, fk.w*0.3+0.22, wFoamV*(0.75+0.6*lump));
    if(fr>0.02){ float fc = 1.-smoothstep(fr*0.7, fr, fd); dome = max(0.,1.-fd/fr)*0.6*(1.-cov); cov = max(cov, fc); }
  }
  wFoam = cov*wFoamOp;
  float rim = smoothstep(0.27, 0.7, th);                                      // thickness rolls up from the edge
  float body = rim*rim*(3.-2.*rim);
  wFoamBody = body;
  float soft = wfbm(wP*vec3(17.,12.,17.) + vec3(0., uTime*0.05, 0.));          // gentle dimples
  // micro bubbles: a fine grain everywhere, distinct 1-2 mm bubbles where the foam is thin - only resolved up close
  float fw = length(fwidth(wP));
  float near = 1.-smoothstep(0.0005, 0.0016, fw);
  float grain = (wnoise(wP*620.)*0.6 + wnoise(wP*1300.+5.)*0.4) * (1.-smoothstep(0.0009, 0.003, fw));
  float bub = 0.;
  if(near>0.02){ vec4 bw = wworley(wP*330.); float br = 0.34+0.3*bw.w; bub = sqrt(max(0., 1.-dot(bw.xyz,bw.xyz)/(br*br)))*near; }
  float open = mix(1., 0.3, body);                                             // bubbles show most at edges and in residue
  // the skin: 5-10 mm orange peel everywhere, and wrinkles where it is sagging down a panel
  float stGate = 1.-smoothstep(0.002, 0.007, fw);
  float st = mix(wnoise(q2*125.)*0.55 + wnoise(q2*58.+7.)*0.45, wnoise(q1*125.)*0.55 + wnoise(q1*58.+7.)*0.45, fw1)*stGate + 0.5*(1.-stGate);
  float sag = mix(wnoise(vec3(q2.x*46.+(lump-0.5)*2.5, q2.y*7., q2.z*46.+(lump-0.5)*2.5)), wnoise(vec3(q1.x*46.+(lump-0.5)*2.5, q1.y*7., q1.z*46.+(lump-0.5)*2.5)), fw1);
  wFoamH = cov*wFoamOp*(0.22 + 0.2*dome) + body*(0.7 + 0.35*clamp(th,0.,1.3))
         + cov*body*((billow-0.5)*0.55 + (soft-0.5)*0.14 + (lump-0.5)*0.07 + (col-0.5)*0.3*wSteep)
         + cov*(grain*0.008 + bub*0.11*open + (st-0.5)*0.13 + (sag-0.5)*0.2*wSteep*(0.3+0.7*body));
  // lather scatters light inside itself, so creases only go slightly grey-blue
  wFoamShade = mix(0.74, 1.0, smoothstep(0.1, 0.75, body*0.6 + soft*0.5 + dome*0.3)) * (0.95 + 0.08*grain) * (0.9+0.2*st) * (1.-0.14*near*open*(1.-bub));
  wFoamAO = smoothstep(0.13,0.27,th)*(1.-cov);                                 // contact shadow on the paint beside a thick edge
}

// ---- water: beads on the paint, a moving sheet with rivulets while it is still running off
vec3 wBump = vec3(0.); float wDrop=0.; float wSheet=0.;
float wWetDark = smoothstep(0.,0.45,wWetV);
#if WASH_KIND != 3
if(wWetV>0.02 && wFoam<0.9){
  vec4 wo = wworley(wP*85.); float d=length(wo.xyz); float r=0.22+0.26*fract(wo.w*5.3);
  float present = step(wo.w, wWetV*1.25);
  wDrop = present*(1.-smoothstep(r*0.6, r, d));
  wBump += -(wo.xyz/max(d,1e-3)) * present * smoothstep(r*0.25,r*0.85,d) * (1.-step(r,d)) * 0.9;
  wSheet = smoothstep(0.52,0.9,wWetV);
  vec3 q = wP*vec3(34.,5.,34.)+vec3(0.,uTime*(1.2+2.2*wSteep),0.);
  float riv = wnoise(q), riv2 = wnoise(q*vec3(2.3,1.,2.3)+9.);
  wBump += vec3(riv-.5, 0., riv2-.5)*0.55*wSheet;
  wBump *= (1.-wFoam)*(1.-wDirt*0.6);
}
#endif

// ---- iron remover: clear film first, then it bleeds deep red and drags rusty streaks down
float wIron=0., wRed=0., wRust=0., wRun=0.;
if(wIronV>0.008){
  wRun = wnoise(vec3(wP.x*60., wP.y*5.+uTime*0.16, wP.z*60.));
  float fine = wnoise(wP*vec3(150.,16.,150.)+3.7);
  wIron = smoothstep(0.05,0.32, wIronV*(0.55+0.9*wRun));
  float react = wRedV*(0.5+0.8*fine)*(0.55+0.6*wRun);
  wRed = wIron*smoothstep(0.1,0.62, react);
  wRust = wIron*smoothstep(0.03,0.3, react)*(1.-wRed*0.8);
}
// ---- pressure washer impact: aerated white water racing outwards from where the fan lands
float wJet=0., wJetH=0.;
if(uJet>0.01){
  vec3 jab = uJetB-uJetA; float jt = clamp(dot(wP-uJetA,jab)/max(dot(jab,jab),1e-5), 0., 1.);
  vec3 jq = wP-(uJetA+jab*jt); float jr = length(jq);
  float fall = 1.-smoothstep(0.008, 0.14, jr);
  if(fall>0.){
    vec3 jn = jq/max(jr,1e-3);
    float p1 = fract(uTime*3.), p2 = fract(uTime*3.+0.5);
    float f1 = wnoise((wP-jn*p1*0.3)*vec3(75.)), f2 = wnoise((wP-jn*p2*0.3)*vec3(75.)+17.);
    float fr = mix(f2, f1, 1.-abs(p1*2.-1.));
    wJetH = fr*fall;
    wJet = uJet*smoothstep(0.5,0.86, fr*0.75 + fall*fall*0.6);
  }
}
float wShine = 0.;
#if WASH_KIND == 3
wShine = wChemV*(1.-wFoam);
#endif
`;

const COLOR = /* glsl */ `
{
  vec3 dirtCol = mix(vec3(0.27,0.225,0.17), vec3(0.4,0.35,0.28), wN2);
  #if WASH_KIND == 2
    dirtCol = mix(vec3(0.07,0.06,0.05), vec3(0.2,0.15,0.1), wN2);
  #elif WASH_KIND == 3
    dirtCol = mix(vec3(0.25,0.19,0.12), vec3(0.34,0.27,0.18), wN2);
  #endif
  #if WASH_KIND < 2
    // dust: a pale, chalky veil - the paint colour still reads through it, the gloss does not
    vec3 dustCol = mix(vec3(0.34,0.315,0.275), vec3(0.45,0.415,0.36), wN2*0.6+wN1*0.4);
    // where it lies thick (low on the car) it turns into brown road film and hides the paint
    float wFilm = smoothstep(0.45, 0.95, wDust);
    dustCol = mix(dustCol, vec3(0.29,0.24,0.185)*(0.8+0.4*wN1), wFilm);
    diffuseColor.rgb = mix(diffuseColor.rgb, dustCol, wDust*(0.5+0.38*wFilm));
    // mud: opaque, darker where it is thick and still damp, paler at the dried edges
    vec3 mudCol = mix(vec3(0.33,0.265,0.19), vec3(0.15,0.112,0.078), smoothstep(0.3,0.75,wMudTone));
    diffuseColor.rgb = mix(diffuseColor.rgb, mudCol*(0.85+0.3*wN2), wMud*0.97);
    vec3 pooCol = mix(vec3(0.84,0.83,0.76), vec3(0.62,0.6,0.5), wN2*0.5);
    pooCol = mix(pooCol, mix(vec3(0.2,0.19,0.11), vec3(0.34,0.25,0.12), wN2), wPooCore*0.85);
    diffuseColor.rgb = mix(diffuseColor.rgb, pooCol, wPoo*0.96);
  #else
    diffuseColor.rgb = mix(diffuseColor.rgb, dirtCol, wDirt*0.93);
  #endif
  #if WASH_KIND == 3
    diffuseColor.rgb *= 1. - 0.45*wWetDark;
    diffuseColor.rgb = mix(diffuseColor.rgb, diffuseColor.rgb*0.3, wShine);
  #else
    diffuseColor.rgb *= 1. - 0.35*wWetDark*wDirt;
  #endif
  // iron remover
  diffuseColor.rgb *= 1. - 0.25*wIron;
  diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.27,0.075,0.018), wRust*0.7);
  vec3 blood = mix(vec3(0.17,0.006,0.014), vec3(0.045,0.0,0.004), smoothstep(0.25,0.85,wRedV*(0.6+0.7*wRun)));
  diffuseColor.rgb = mix(diffuseColor.rgb, blood, wRed*0.95);
  // foam, tinted by the grime it has picked up
  vec3 foamCol = mix(vec3(0.66,0.65,0.66), vec3(0.93,0.915,0.89), smoothstep(0.76,1.,wFoamShade)) * wTint;
  #if WASH_KIND == 3
    vec3 grime = vec3(0.50,0.36,0.14);
  #else
    vec3 grime = vec3(0.47,0.42,0.34);
  #endif
  foamCol = mix(foamCol, grime*(0.75+0.45*wFoamShade), smoothstep(0.05,0.8,wGrimeV)*0.85);
  foamCol = mix(foamCol, blood*2.2+vec3(0.1,0.0,0.0), wRed*0.6);
  diffuseColor.rgb *= 1.-0.4*wFoamAO;
  diffuseColor.rgb = mix(diffuseColor.rgb, foamCol, wFoam);
  totalEmissiveRadiance += foamCol*0.012*wFoam;   // stays bright in the shade, like real lather
  diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.88,0.93,0.97), wJet*0.7);
  #if WASH_KIND == 1
    diffuseColor.a = max(diffuseColor.a, max(max(max(wDust*0.5, wPoo), wMud), max(max(wFoam, wJet*0.7), max(wDrop*0.4, max(wRed, wRust*0.6)))));
  #endif
}
`;

const ROUGH = /* glsl */ `
#if WASH_KIND < 2
  // even a thin film of dust kills the mirror finish
  roughnessFactor = mix(roughnessFactor, 0.95, max(max(smoothstep(0.,0.28,wDust), wMud), wPoo));
#else
  roughnessFactor = mix(roughnessFactor, 0.93, wDirt);
#endif
#if WASH_KIND == 3
  roughnessFactor = mix(roughnessFactor, 0.32, max(wWetDark*0.75, wShine*0.9));
#else
  roughnessFactor = mix(roughnessFactor, 0.03, max(wDrop, wSheet)*(1.-wDirt*0.6));
#endif
roughnessFactor = mix(roughnessFactor, 0.07, wIron);
roughnessFactor = mix(roughnessFactor, 0.9, wFoam);
roughnessFactor = mix(roughnessFactor, 0.35, wJet);
`;

const METAL = /* glsl */ `
metalnessFactor *= (1.-max(max(max(smoothstep(0.,0.35,wDust), wPoo), wMud), max(wFoam, max(wRed, wRust*0.7))));
`;

const NORMAL = /* glsl */ `
{
  vec3 wbv = (viewMatrix*vec4(wBump,0.)).xyz;
  normal = wSafeN(normal + wbv - dot(wbv,normal)*normal, normal);
  float wh = wFoamH*0.02 + uJet*wJetH*0.004 + (wDust*wN2*0.0006 + wMudH*0.0035 + wPoo*(0.5+wPooCore)*0.0016)*(1.-wFoam) + wIron*wRun*0.0025;
  if(wh>0.00001) normal = wPerturb(-vViewPosition, normal, wh);
  #ifdef USE_CLEARCOAT
    wCoatN = wSafeN(wCoatN + wbv - dot(wbv,wCoatN)*wCoatN, wCoatN);
    if(wh>0.00001) wCoatN = wPerturb(-vViewPosition, wCoatN, wh);
  #endif
}
`;

// Lather is matt: no mirror highlights off the studio lights, and however hard it is lit it rolls off below
// white instead of clipping, so the relief in it stays readable.
const FOAM_LIGHT = /* glsl */ `
if(wFoam>0.001){
  float wl = max(outgoingLight.r, max(outgoingLight.g, outgoingLight.b));
  outgoingLight = mix(outgoingLight, outgoingLight*(1.35/(1.+wl/1.4)), wFoam);
}
`;

const CLEARCOAT = /* glsl */ `
material.specularColor *= 1.-0.9*wFoam;
material.specularF90 *= 1.-0.9*wFoam;
#ifdef USE_CLEARCOAT
  material.clearcoat *= (1.-max(max(max(smoothstep(0.,0.22,wDust), wPoo), wMud), wFoam));
#endif
`;

export function patchWash(material, kind) {
  material.defines = { ...(material.defines || {}), WASH_KIND: kind };
  material.onBeforeCompile = (shader) => {
    Object.assign(shader.uniforms, washUniforms);
    shader.vertexShader = shader.vertexShader
      .replace('#include <common>', '#include <common>\nvarying vec3 vWashPos;')
      .replace('#include <project_vertex>', '#include <project_vertex>\nvWashPos = (modelMatrix*vec4(transformed,1.)).xyz;');
    shader.fragmentShader = shader.fragmentShader
      .replace('#include <common>', '#include <common>\n' + PARS)
      .replace('#include <clipping_planes_fragment>', '#include <clipping_planes_fragment>\n' + SAMPLE)
      .replace('#include <color_fragment>', '#include <color_fragment>\n' + COLOR)
      .replace('#include <roughnessmap_fragment>', '#include <roughnessmap_fragment>\n' + ROUGH)
      .replace('#include <metalnessmap_fragment>', '#include <metalnessmap_fragment>\n' + METAL)
      .replace('#include <normal_fragment_maps>', 'vec3 wCoatN = normal;\n#include <normal_fragment_maps>\n' + NORMAL)
      // the clearcoat lies smooth over the paint: it takes the wash relief (foam, mud, drops) but not the
      // flake normal map underneath, or the whole car glitters instead of mirroring the room
      .replace('#include <clearcoat_normal_fragment_maps>', '#include <clearcoat_normal_fragment_maps>\n#ifdef USE_CLEARCOAT\nclearcoatNormal = wCoatN;\n#endif')
      .replace('#include <lights_physical_fragment>', '#include <lights_physical_fragment>\n' + CLEARCOAT)
      .replace('#include <opaque_fragment>', FOAM_LIGHT + '\n#include <opaque_fragment>');
  };
  return material;
}
