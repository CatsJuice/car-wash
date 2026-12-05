// Injects the dirt / foam / water / chemical layers into three's physical material.
// State lives in two 3D textures wrapped around the car (see wash.js for the channel layout).
import * as THREE from 'three';

export const washUniforms = {
  uWash: { value: null },
  uWash2: { value: null },
  uWashMin: { value: new THREE.Vector3() },
  uWashInv: { value: new THREE.Vector3(1, 1, 1) },
  uTime: { value: 0 },
};

const PARS = /* glsl */ `
precision highp sampler3D;
uniform sampler3D uWash;
uniform sampler3D uWash2;
uniform vec3 uWashMin;
uniform vec3 uWashInv;
uniform float uTime;
varying vec3 vWashPos;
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
vec3 wPerturb(vec3 sp, vec3 sn, float h){
  vec3 sx=dFdx(sp), sy=dFdy(sp); vec2 dh=vec2(dFdx(h),dFdy(h));
  vec3 r1=cross(sy,sn), r2=cross(sn,sx); float det=dot(sx,r1);
  vec3 g=sign(det)*(dh.x*r1+dh.y*r2); return normalize(abs(det)*sn-g); }
`;

const SAMPLE = /* glsl */ `
vec3 wP = vWashPos;
vec3 wUvw = (wP-uWashMin)*uWashInv;
vec4 wS = texture(uWash, wUvw);
vec4 wT = texture(uWash2, wUvw);
float wDirtV=wS.r, wFoamV=wS.g, wWetV=wS.b, wChemV=wS.a, wIronV=wT.r, wRedV=wT.g, wGrimeV=wT.b;
vec3 wNg = normalize(cross(dFdx(wP), dFdy(wP)));
float wSteep = sqrt(max(0., 1.-wNg.y*wNg.y));
float wDetail = 1. - smoothstep(0.0025, 0.008, length(fwidth(wP)));
float wN1=wfbm(wP*vec3(9.,3.5,9.)), wN2=wnoise(wP*48.);
// ---- dirt. On paint and glass the one channel carries two layers: up to ~0.6 a dry film of road dust,
// above that caked mud thrown up by the wheels. Rims and tyres just get grime.
float wDust=0., wMud=0., wMudH=0., wMudTone=0.;
#if WASH_KIND < 2
  wDust = smoothstep(0.3, 0.95, min(wDirtV,0.6)/0.6 * (0.85+0.3*wN1));   // what a pre-wash leaves (~0.24) is barely a haze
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
  float wDirt = max(wDust, wMud);
#else
  float wDirt = smoothstep(0.08,0.85, wDirtV*(0.7+0.6*wN1)) * (0.8+0.2*wN2);
  wDust = wDirt;
#endif

// ---- foam: a dense, creamy blanket (think shaving cream) - smooth pillowy surface, rounded sagging
// edges, and a grain of micro bubbles that only shows up close
float wFoam=0., wFoamH=0., wFoamShade=1., wBub=0.;
if(wFoamV>0.015){
  vec3 fq = wP*vec3(5.,3.2,5.) + vec3(0., uTime*0.05, 0.);
  float billow = wfbm(fq);                                                   // slow, broad swells
  float runs = wnoise(vec3(wP.x*30., wP.y*3.2+uTime*0.05, wP.z*30.));         // fingers where it sags
  float th = wFoamV*1.7 + (billow-0.5)*0.32 + (runs-0.5)*0.6*wSteep*(1.-smoothstep(0.25,0.6,wFoamV));
  wFoam = smoothstep(0.26, 0.4, th);
  float rim = smoothstep(0.26, 0.62, th);                                    // thickness rolls up from the edge
  float body = rim*rim*(3.-2.*rim);
  float soft = wfbm(wP*vec3(17.,12.,17.) + vec3(0., uTime*0.05, 0.));         // gentle dimples
  float grain = (wnoise(wP*620.)*0.6 + wnoise(wP*1300.+5.)*0.4) * wDetail;    // 1-2 mm micro bubbles
  wBub = grain;
  wFoamH = body*(0.8 + 0.35*clamp(th,0.,1.3)) + wFoam*((billow-0.5)*0.9 + (soft-0.5)*0.5) + grain*0.045*wFoam;
  // creamy foam scatters light inside itself, so creases only go slightly grey-blue
  wFoamShade = mix(0.84, 1.0, smoothstep(0.1, 0.75, body*0.6 + soft*0.5)) * (0.94 + 0.1*grain);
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
  vec3 foamCol = mix(vec3(0.78,0.83,0.9), vec3(0.985,0.988,0.99), smoothstep(0.84,1.,wFoamShade));
  #if WASH_KIND == 3
    vec3 grime = vec3(0.50,0.36,0.14);
  #else
    vec3 grime = vec3(0.47,0.42,0.34);
  #endif
  foamCol = mix(foamCol, grime*(0.75+0.45*wFoamShade), smoothstep(0.05,0.8,wGrimeV)*0.85);
  foamCol = mix(foamCol, blood*2.2+vec3(0.1,0.0,0.0), wRed*0.6);
  diffuseColor.rgb = mix(diffuseColor.rgb, foamCol, wFoam*(0.9+0.1*smoothstep(0.2,0.5,wFoamV)));
  totalEmissiveRadiance += foamCol*0.05*wFoam;   // stays bright in the shade, like real lather
  #if WASH_KIND == 1
    diffuseColor.a = max(diffuseColor.a, max(max(wDust*0.5, wMud), max(wFoam, max(wDrop*0.4, max(wRed, wRust*0.6)))));
  #endif
}
`;

const ROUGH = /* glsl */ `
#if WASH_KIND < 2
  // even a thin film of dust kills the mirror finish
  roughnessFactor = mix(roughnessFactor, 0.95, max(smoothstep(0.,0.28,wDust), wMud));
#else
  roughnessFactor = mix(roughnessFactor, 0.93, wDirt);
#endif
#if WASH_KIND == 3
  roughnessFactor = mix(roughnessFactor, 0.32, max(wWetDark*0.75, wShine*0.9));
#else
  roughnessFactor = mix(roughnessFactor, 0.03, max(wDrop, wSheet)*(1.-wDirt*0.6));
#endif
roughnessFactor = mix(roughnessFactor, 0.07, wIron);
roughnessFactor = mix(roughnessFactor, 0.86, wFoam);
`;

const METAL = /* glsl */ `
metalnessFactor *= (1.-max(max(smoothstep(0.,0.35,wDust), wMud), max(wFoam, max(wRed, wRust*0.7))));
`;

const NORMAL = /* glsl */ `
{
  vec3 wbv = (viewMatrix*vec4(wBump,0.)).xyz;
  normal = normalize(normal + wbv - dot(wbv,normal)*normal);
  float wh = wFoamH*0.016 + wDust*wN2*0.0006 + wMudH*0.0035 + wIron*wRun*0.0025;
  if(wh>0.00001) normal = wPerturb(-vViewPosition, normal, wh);
}
`;

const CLEARCOAT = /* glsl */ `
#ifdef USE_CLEARCOAT
  material.clearcoat *= (1.-max(max(smoothstep(0.,0.22,wDust), wMud), wFoam));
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
      .replace('#include <normal_fragment_maps>', '#include <normal_fragment_maps>\n' + NORMAL)
      .replace('#include <clearcoat_normal_fragment_maps>', '#include <clearcoat_normal_fragment_maps>\n#ifdef USE_CLEARCOAT\nclearcoatNormal = normal;\n#endif')
      .replace('#include <lights_physical_fragment>', '#include <lights_physical_fragment>\n' + CLEARCOAT);
  };
  return material;
}
