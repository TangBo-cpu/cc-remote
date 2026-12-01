#include <flutter/runtime_effect.glsl>

uniform vec2 uTextureSize;
uniform sampler2D uBackdrop;
uniform vec2 uSize;
uniform vec4 uRadii;
uniform vec4 uTint;
uniform vec4 uBounds;
uniform vec4 uOptics;

out vec4 fragColor;

vec4 backdrop(vec2 uv) {
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  // Impeller's sampler clamps at the texture edge.
  return texture(uBackdrop, uv);
}

vec4 sampleDiffused(vec2 uv, vec2 radiusUv) {
  // Concentric 1 + 6 + 12 area-weighted Gaussian disk with staggered inner ring.
  // Antisymmetric tap pairs preserve linear gradients and suppress text ghosting.
  const float w0 = 0.0940;
  const float w1 = 0.0998;
  const float w2 = 0.0256;

  vec4 sum = backdrop(uv) * w0;

  // Inner ring (6 taps at 0.46r, angles 15° + k*60°)
  vec2 r1 = radiusUv * 0.46;
  sum += backdrop(uv + vec2( 0.965926,  0.258819) * r1) * w1;
  sum += backdrop(uv + vec2( 0.258819,  0.965926) * r1) * w1;
  sum += backdrop(uv + vec2(-0.707107,  0.707107) * r1) * w1;
  sum += backdrop(uv + vec2(-0.965926, -0.258819) * r1) * w1;
  sum += backdrop(uv + vec2(-0.258819, -0.965926) * r1) * w1;
  sum += backdrop(uv + vec2( 0.707107, -0.707107) * r1) * w1;

  // Outer ring (12 taps at 1.00r, angles k*30°)
  sum += backdrop(uv + vec2( 1.000000,  0.000000) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.866025,  0.500000) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.500000,  0.866025) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.000000,  1.000000) * radiusUv) * w2;
  sum += backdrop(uv + vec2(-0.500000,  0.866025) * radiusUv) * w2;
  sum += backdrop(uv + vec2(-0.866025,  0.500000) * radiusUv) * w2;
  sum += backdrop(uv + vec2(-1.000000,  0.000000) * radiusUv) * w2;
  sum += backdrop(uv + vec2(-0.866025, -0.500000) * radiusUv) * w2;
  sum += backdrop(uv + vec2(-0.500000, -0.866025) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.000000, -1.000000) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.500000, -0.866025) * radiusUv) * w2;
  sum += backdrop(uv + vec2( 0.866025, -0.500000) * radiusUv) * w2;

  return sum;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uTextureSize;
  vec2 point = ((uv - uBounds.xy) / uBounds.zw - 0.5) * uSize;
  float radius = point.y < 0.0
      ? (point.x < 0.0 ? uRadii.x : uRadii.y)
      : (point.x < 0.0 ? uRadii.w : uRadii.z);
  vec2 q = abs(point) - uSize * 0.5 + radius;
  vec2 corner = max(q, 0.0);
  float cornerLength = length(corner);
  float distance = cornerLength + min(max(q.x, q.y), 0.0) - radius;
  vec2 normal = cornerLength > 0.001
      ? (corner / cornerLength) * sign(point)
      : (q.x > q.y ? vec2(sign(point.x), 0.0) : vec2(0.0, sign(point.y)));

  float bevel = uOptics.x > 0.001 ? uOptics.x : 5.0;
  float refractPx = uOptics.y > 0.001 ? uOptics.y : 3.5;
  float centerBlur = max(uOptics.z, 0.0);
  float vibrancy = uOptics.w;

  float inset = max(-distance, 0.0);
  float t = clamp(inset / bevel, 0.0, 1.0);
  bool clearRim = centerBlur > 0.001;
  float edge = clearRim ? 1.0 - t : 1.0 - smoothstep(0.0, bevel, inset);
  // Monotonic convex bezel curve (max slope = 2*refractPx/bevel < 1) avoids
  // caustic fold-over and character scrambling when text crosses the edge.
  float bend = edge * edge;
  // Keep docked square-bottom composer seam calm when keyboard is visible.
  float dockMask = (clearRim && uRadii.z < 0.5 && uRadii.w < 0.5 && point.y > 0.0)
      ? (1.0 - max(normal.y, 0.0) * 0.85)
      : 1.0;

  vec2 refracted = uv - normal * (refractPx * bend * dockMask) / uSize * uBounds.zw;
  float blurRadius = centerBlur * smoothstep(0.10, 0.85, t);
  vec4 color = blurRadius > 0.05
      ? sampleDiffused(refracted, vec2(blurRadius) / uSize * uBounds.zw)
      : backdrop(refracted);

  if (vibrancy > 0.001 && color.a > 0.001) {
    vec3 unpremul = color.rgb / color.a;
    float luma = dot(unpremul, vec3(0.2126, 0.7152, 0.0722));
    vec3 vivid = clamp(mix(vec3(luma), unpremul, 1.0 + vibrancy), 0.0, 1.0);
    color.rgb = vivid * color.a;
  }

  float tintDrop = clearRim ? 0.85 : 0.75;
  float tint = uTint.a * (1.0 - tintDrop * edge * edge);
  color = mix(color, vec4(uTint.rgb, 1.0), tint);

  float light = dot(normal, normalize(vec2(-0.55, -0.83)));
  float tintLuma = dot(uTint.rgb, vec3(0.2126, 0.7152, 0.0722));
  if (clearRim && uTint.a > 0.001 && tintLuma > 0.5) {
    // Subtle inner rim depth crease so light-mode clear glass separates cleanly from white paper.
    float innerRim = smoothstep(0.0, 0.18, t) * (1.0 - smoothstep(0.18, 0.58, t));
    color.rgb *= 1.0 - 0.032 * innerRim * dockMask;
  }
  float glintBase = clearRim ? (tintLuma <= 0.5 ? 0.045 : 0.04) : 0.03;
  float glintDir = clearRim ? (tintLuma <= 0.5 ? 0.105 : 0.065) : 0.05;
  float glintBounce = clearRim && tintLuma <= 0.5 ? 0.045 * max(-light, 0.0) : 0.0;
  float glint = bend * edge * (glintBase + glintDir * max(light, 0.0) + glintBounce) * dockMask;
  color.rgb = mix(color.rgb, vec3(color.a), glint);
  fragColor = color;
}
