#version 440

// Ported from prism_ui/shaders/liquid_glass.frag (FlClash Liquid Glass) for Qt 6 ShaderEffect.
// Modified for Gemini Serial on 2026-12-06. See licenses/prism_ui/NOTICE.md.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 surfaceSize;
    vec4 lensRect;        // (x, y, width, height) in dp
    float pixelSize;      // dp per device pixel
    float presence;       // 0..1
    float darkMode;       // 0 or 1
    float cornerRadius;   // corner radius in dp
    // Exact Impeller superellipse octant params (from prism_ui _superellipseOctant).
    vec4 alongCurve;      // (n, joint.x, joint.y, arcRadius) for halfWidth
    vec4 acrossCurve;     // (n, joint.x, joint.y, arcRadius) for halfHeight
    vec4 arcCenters;      // (alongCenter.x, alongCenter.y, acrossCenter.x, acrossCenter.y)
    // prism_ui LiquidGlassStyle parameters.
    vec4 tint;            // straight-alpha RGBA
    vec4 optics;          // (refraction, saturation, brightness, contrast)
    vec4 shapeOpt;        // (bevel, blur, rimBlur, shadowStrength)
    vec4 lightOpt;        // (rim, rimWidth, endShade, dispersion)
    vec4 rimOpt;          // (rimTail, rimFocus, rimAdded, hairlineSide)
    vec4 edgeOpt;         // (hairline, rimLineSide, rimLineCorner, rimLineFlat)
    // prism_ui LiquidGlassRim shine parameters (menu & alert).
    vec4 shineTurns0;
    vec4 shineTurns1;
    vec4 shineLit0;
    vec4 shineLit1;
    vec2 deformation;
} ubuf;

layout(binding = 1) uniform sampler2D source;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);
const float kGoldenAngle = 2.39996322973;
const float kFrostReach = 2.07846096908;
// Measured on iOS 27 (prism_ui): hairline width in dp and max channel darken.
const float kLine = 0.67;
const float kLineCap = 0.298;
const float kCornerGap = 0.03;
const float kEndShade = 3.0;
const float kPartReach = 10.0;
const float kPartHold = 7.0;
const float kRimTail = 4.5;
const float kSteadyFrost = 8.0;

// Exact _shineBands from prism_ui/lib/liquid_glass.dart.
const vec4 kShineEnds0 = vec4(1.0 / 3.0, 2.0 / 3.0, 1.0, 5.0 / 3.0);
const vec4 kShineEnds1 = vec4(7.0 / 3.0, 3.0, 11.0 / 3.0, 13.0 / 3.0);
const vec4 kShineEnds2 = vec4(5.0, 5.0, 5.0, 5.0);
const vec4 kShineShares0 = vec4(1.0, 0.7, 0.47, 0.18);
const vec4 kShineShares1 = vec4(0.12, 0.085, 0.065, 0.045);
const vec4 kShineShares2 = vec4(0.035, 0.0, 0.0, 0.0);

vec4 sampleGlass(vec2 pointInSurface)
{
    vec2 uv = clamp(pointInSurface / max(ubuf.surfaceSize, vec2(1.0)), vec2(0.0), vec2(1.0));
    return texture(source, uv);
}

// 16-tap Vogel disc Gaussian blur for uneven rimBlur (e.g. raised lens rim).
vec4 frostDisc16(vec2 centerDp, float reachDp, float falloff)
{
    vec2 invSize = 1.0 / max(ubuf.surfaceSize, vec2(1.0));
    float decay = exp(-falloff / 16.0);
    float weight = sqrt(decay);
    vec2 turn = vec2(cos(kGoldenAngle), sin(kGoldenAngle));
    vec2 ray = vec2(1.0, 0.0);
    vec4 sum = vec4(0.0);
    float total = 0.0;
    for (int i = 0; i < 16; i++) {
        float spread = sqrt((float(i) + 0.5) / 16.0);
        vec2 uv = clamp((centerDp + ray * reachDp * spread) * invSize, vec2(0.0), vec2(1.0));
        sum += texture(source, uv) * weight;
        total += weight;
        weight *= decay;
        ray = vec2(ray.x * turn.x - ray.y * turn.y, ray.x * turn.y + ray.y * turn.x);
    }
    return sum / total;
}

vec4 sampleFrosted(vec2 pointInSurface, float extraFrostDp)
{
    float sigmaPx = extraFrostDp / max(ubuf.pixelSize, 0.25);
    float reachPx = max(sigmaPx - 0.5, 0.0) * kFrostReach;
    if (reachPx <= 0.05) {
        return sampleGlass(pointInSurface);
    }
    float ratio = reachPx / max(sigmaPx, 1e-4);
    float falloff = 0.5 * ratio * ratio;
    return frostDisc16(pointInSurface, reachPx * ubuf.pixelSize, falloff);
}

vec4 sampleBehind(vec2 pointInSurface)
{
    float blur = ubuf.shapeOpt.y;
    if (blur >= kSteadyFrost || blur <= 0.1) {
        return sampleGlass(pointInSurface);
    }
    vec2 spread = vec2(blur, -blur);
    return 0.25 * (sampleGlass(pointInSurface + spread.xx)
        + sampleGlass(pointInSurface + spread.yy)
        + sampleGlass(pointInSurface + spread.xy)
        + sampleGlass(pointInSurface + spread.yx));
}

float roundedBoxDistance(vec2 p, vec2 halfSize, float radius)
{
    vec2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec2 roundedBoxNormal(vec2 p, vec2 halfSize, float radius)
{
    vec2 q = abs(p) - halfSize + radius;
    vec2 n = q.x > 0.0 && q.y > 0.0
        ? normalize(q)
        : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
    return n * vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
}

// Exact Impeller rounded superellipse octant inset (prism_ui/shaders/liquid_glass.frag).
float octantInset(vec2 point, float a, vec4 curve, vec2 center)
{
    vec2 fromCenter = point - center;
    vec2 toJoint = curve.yz - center;
    if (toJoint.x * fromCenter.y < toJoint.y * fromCenter.x) {
        return curve.w - length(fromCenter);
    }
    float n = curve.x;
    vec2 s = max(point, 0.0) / max(a, 1e-4);
    float major = max(max(s.x, s.y), 1e-4);
    float norm = major * pow(1.0 + pow(min(s.x, s.y) / major, n), 1.0 / n);
    vec2 slope = pow(max(s / norm, vec2(1e-5)), vec2(n - 1.0));
    return a * (1.0 - norm) / max(length(slope), 1e-4);
}

float cornerInset(vec2 p, vec2 halfSize)
{
    vec2 q = abs(p);
    if (ubuf.alongCurve.x < 2.0) {
        return min(halfSize.x - q.x, halfSize.y - q.y);
    }
    float c = halfSize.x - halfSize.y;
    if (q.y + c >= q.x) {
        return octantInset(vec2(q.x, q.y + c), halfSize.x, ubuf.alongCurve, ubuf.arcCenters.xy);
    }
    return octantInset(vec2(q.y, q.x - c), halfSize.y, ubuf.acrossCurve, ubuf.arcCenters.zw);
}

// Exact LiquidGlassRim band average over [a, b] in dp from the superellipse rim.
float shineAcross(float a, float b)
{
    float sum = 0.0;
    vec4 starts0 = vec4(0.0, kShineEnds0.xyz);
    sum += dot(kShineShares0, max(min(vec4(b), kShineEnds0) - max(vec4(a), starts0), 0.0));
    vec4 starts1 = vec4(kShineEnds0.w, kShineEnds1.xyz);
    sum += dot(kShineShares1, max(min(vec4(b), kShineEnds1) - max(vec4(a), starts1), 0.0));
    vec4 starts2 = vec4(kShineEnds1.w, kShineEnds2.xyz);
    sum += dot(kShineShares2, max(min(vec4(b), kShineEnds2) - max(vec4(a), starts2), 0.0));
    return sum / max(b - a, 1e-4);
}

// Exact LiquidGlassRim sweep brightness around the perimeter by angle from vertical.
float shineAround(float turn)
{
    vec4 startTurns = ubuf.shineTurns0;
    vec4 lastTurns = ubuf.shineTurns1;
    vec4 startLit = ubuf.shineLit0;
    vec4 lastLit = ubuf.shineLit1;
    vec4 firstEnds = vec4(startTurns.yzw, lastTurns.x);
    vec3 lastEnds = lastTurns.yzw;
    vec4 firstRise = vec4(startLit.yzw, lastLit.x) - startLit;
    vec3 lastRise = lastLit.yzw - lastLit.xyz;
    return startLit.x
        + dot(firstRise, clamp((turn - startTurns) / max(firstEnds - startTurns, 1e-5), 0.0, 1.0))
        + dot(lastRise, clamp((turn - lastTurns.xyz) / max(lastEnds - lastTurns.xyz, 1e-5), 0.0, 1.0));
}

// Exact LiquidGlassRim.paintLine horizontal gradient alpha for the 0.67 dp outer hairline.
float rimLineAlpha(float xNorm, float across)
{
    float x = min(xNorm, 1.0 - xNorm);
    float q = max(across * 0.25, 1e-4);
    float a = max(across, q + 1e-4);
    if (x <= q) {
        return mix(ubuf.edgeOpt.y, ubuf.edgeOpt.z, x / q);
    }
    if (x <= a) {
        return mix(ubuf.edgeOpt.z, ubuf.edgeOpt.w, (x - q) / (a - q));
    }
    return ubuf.edgeOpt.w;
}

void main()
{
    vec2 size = max(ubuf.surfaceSize, vec2(1.0));
    vec2 pixel = qt_TexCoord0 * size;
    vec2 paneSize = max(ubuf.lensRect.zw, vec2(1.0));
    vec2 halfSize = paneSize * 0.5;
    float halfMinor = min(halfSize.x, halfSize.y);
    vec2 origin = ubuf.lensRect.xy;
    vec2 center = origin + halfSize;
    vec2 local = pixel - center;

    // Gentle elastic drag deformation (when dragged).
    vec2 normLocal = clamp(local / halfSize, vec2(-1.5), vec2(1.5));
    vec2 centered = local - ubuf.deformation * halfSize * (vec2(1.0) - normLocal.yx * normLocal.yx);

    float radius = min(max(ubuf.cornerRadius, 0.0), halfMinor);
    float sdRound = roundedBoxDistance(centered, halfSize, radius);
    float inset = max(-sdRound, 0.0);
    vec2 normal = roundedBoxNormal(centered, halfSize, radius);

    // Exact signed inset to the Impeller superellipse (exact near the boundary; circular box far away).
    float signedEdge = sdRound > (2.0 + kCornerGap * radius)
        ? -sdRound
        : (inset > 12.0 + kCornerGap * radius ? inset : cornerInset(centered, halfSize));

    float px = max(ubuf.pixelSize, 0.35);
    float paneMask = smoothstep(-0.5 * px, 0.5 * px, signedEdge);

    // Optional soft drop shadow for standalone pill/lens surfaces (popups use RectangularShadow).
    float shadow = 0.0;
    if (ubuf.shapeOpt.w > 0.001) {
        float shadowDist = roundedBoxDistance(centered - vec2(0.0, 5.0), halfSize, radius);
        shadow = exp(-max(shadowDist, 0.0) / 5.0)
               * mix(0.055, 0.165, ubuf.darkMode) * ubuf.presence * ubuf.shapeOpt.w;
    }

    // Exact LiquidGlassRim.paintLine: 0.67 dp hairline just outside the superellipse.
    float rimLine = 0.0;
    if (ubuf.edgeOpt.y > 0.001 && signedEdge < px && signedEdge > -(kLine + px)) {
        // Stroke centered at signedEdge = -kLine * 0.5 with width kLine.
        float distFromStroke = abs(signedEdge + kLine * 0.5);
        float strokeCov = 1.0 - smoothstep(kLine * 0.5 - 0.5 * px, kLine * 0.5 + 0.5 * px, distFromStroke);
        float xNorm = clamp((centered.x + halfSize.x) / paneSize.x, 0.0, 1.0);
        float across = min(radius / paneSize.x, 0.4);
        rimLine = strokeCov * rimLineAlpha(xNorm, across) * ubuf.presence;
    }

    if (paneMask <= 0.0001) {
        float outAlpha = clamp(rimLine + shadow * (1.0 - rimLine), 0.0, 1.0);
        fragColor = vec4(0.0, 0.0, 0.0, outAlpha) * ubuf.qt_Opacity;
        return;
    }

    float edge = max(signedEdge, 0.0);
    bool lens = ubuf.optics.x < 0.0;

    // Exact prism_ui refraction (lines 472-489 of prism_ui/shaders/liquid_glass.frag).
    float bevel = max(min(ubuf.shapeOpt.x, halfMinor * 0.5), 1e-3);
    float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);
    vec2 shift;
    if (lens) {
        // FlClash raised lens: ~16% interior magnification + outward bevel curvature.
        vec2 magShift = -centered * (0.14 * ubuf.presence);
        shift = magShift + normal * (-ubuf.optics.x)
              * smoothstep(0.0, bevel, inset)
              * (1.0 - smoothstep(bevel, halfMinor, inset));
    } else {
        float depth = min(ubuf.optics.x, halfMinor) * (1.0 - sqrt(1.0 - rise * rise));
        shift = -normal * depth;
    }
    float extraFrost = ubuf.shapeOpt.z * rise * rise;

    vec4 base = sampleFrosted(pixel + shift * ubuf.presence, extraFrost);

    // Exact prism_ui chromatic dispersion along normal.yx (lens only; 0 on menu/alert).
    if (ubuf.lightOpt.w > 0.0 && inset < kPartReach) {
        vec2 part = normal.yx * 0.5 * ubuf.lightOpt.w
            * (0.6 + 0.4 * abs(normal.y) * max(1.0 - inset / kPartHold, 0.0))
            * (1.0 - smoothstep(kPartHold, kPartReach, inset))
            * ubuf.presence;
        vec4 red = sampleFrosted(pixel + shift * ubuf.presence + part, extraFrost);
        vec4 blue = sampleFrosted(pixel + shift * ubuf.presence - part, extraFrost);
        base = vec4(red.r, base.g, blue.b, max(base.a, max(red.a, blue.a)));
    }

    float alpha = base.a;
    vec3 color = base.rgb / max(alpha, 1e-4);
    color = mix(vec3(dot(color, kLuma)), color, ubuf.optics.y) * ubuf.optics.z;
    if (ubuf.lightOpt.z > 0.0) {
        color *= 1.0 - ubuf.lightOpt.z * abs(normal.x) * exp(-inset / kEndShade);
    }

    // Exact prism_ui 5-point backdrop contrast thickening (lines 517-534).
    float clash = 0.0;
    float contrast = ubuf.optics.w;
    if (abs(contrast) > 0.0001) {
        vec4 behind = sampleBehind(origin + halfSize)
            + sampleBehind(origin + halfSize * vec2(0.4, 0.6))
            + sampleBehind(origin + halfSize * vec2(1.6, 0.6))
            + sampleBehind(origin + halfSize * vec2(0.4, 1.4))
            + sampleBehind(origin + halfSize * vec2(1.6, 1.4));
        behind *= 0.2;
        float behindLuma = dot(behind.rgb / max(behind.a, 1e-4), kLuma);
        clash = clamp(
            (sign(contrast) * (dot(ubuf.tint.rgb, kLuma) - behindLuma) - 0.3) / 0.5,
            0.0,
            1.0
        );
    }
    float cover = ubuf.tint.a + (1.0 - ubuf.tint.a) * clash * abs(contrast);
    float coverage = alpha * (1.0 - cover) + cover;
    vec3 glass = color * alpha * (1.0 - cover) + ubuf.tint.rgb * cover;

    // Exact prism_ui bar/pill/lens rim highlight (lines 544-557).
    if (ubuf.lightOpt.x > 0.0) {
        float within = max(edge - kLine, 0.0);
        float facing;
        if (lens) {
            facing = smoothstep(0.65, 0.95, abs(normal.y));
        } else {
            float rise2 = normal.y * normal.y;
            float rise4 = rise2 * rise2;
            float rise16 = rise4 * rise4 * rise4 * rise4;
            facing = mix(rise2, 0.5 * rise2 * abs(normal.y) * (1.0 + rise16), ubuf.rimOpt.y);
        }
        float band = clamp(1.0 - within / max(ubuf.lightOpt.y, 1e-3), 0.0, 1.0);
        float tail = clamp(1.0 - max(inset - kLine, 0.0) / kRimTail, 0.0, 1.0);
        float shine = min(ubuf.lightOpt.x * facing * mix(band, tail, ubuf.rimOpt.x), 1.0);
        float rimBase = lens ? max(coverage, 0.85) : coverage;
        glass += (vec3(rimBase) - (1.0 - ubuf.rimOpt.z) * glass) * shine;
        if (lens) {
            coverage = max(coverage, shine * 0.85);
        }
    }

    // Exact prism_ui inner dark hairline for controls/lens (lines 564-572).
    if (ubuf.edgeOpt.x > 0.0 || ubuf.rimOpt.w > 0.0) {
        float line = clamp((kLine - edge) / px + 0.5, 0.0, 1.0);
        if (line > 0.0) {
            float across = abs(normal.x);
            float darken = mix(ubuf.edgeOpt.x, ubuf.rimOpt.w, across * across * across);
            vec4 under = sampleGlass(pixel);
            if (under.a < 0.05) {
                float lineAlpha = kLineCap * darken * line;
                glass *= (1.0 - lineAlpha);
                coverage = clamp(coverage + lineAlpha * (1.0 - coverage), 0.0, 1.0);
            } else {
                vec3 dark = max(under.rgb - kLineCap * under.a, 0.22 * under.rgb);
                glass = mix(glass, mix(under.rgb, dark, darken), line);
                coverage = mix(coverage, under.a, line);
            }
        }
    }

    // Exact prism_ui LiquidGlassRim 9-band additive menu/alert highlight (lines 582-588).
    if (ubuf.shineLit0.x > 0.0 && edge < 5.0 + px) {
        float turn = atan(abs(centered.x), abs(centered.y));
        float halfPx = 0.5 * px;
        glass += coverage * shineAround(turn) * shineAcross(max(edge - halfPx, 0.0), edge + halfPx);
    }

    vec3 finalGlass = min(glass, vec3(coverage));
    float a = paneMask * ubuf.presence;
    float outerAlpha = clamp(rimLine + shadow * (1.0 - rimLine), 0.0, 1.0);
    float outAlpha = clamp(coverage * a + outerAlpha * (1.0 - a), 0.0, 1.0);
    fragColor = vec4(finalGlass * a, outAlpha) * ubuf.qt_Opacity;
}
