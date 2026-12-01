#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// The status dot, a flat disc in its own color, with the scanner's light as a glowing band across
/// it as if it were a ball seen from the front.
///
/// The light is a plane through the ball's center that turns around the horizontal axis, like a
/// beam orbiting the ball. Every pixel is treated as a point on the ball, only to place the band:
/// the points near the plane are lit. Seen from the front, the band comes in at the top (curving
/// up), crosses the middle as a straight line and leaves at the bottom (curving down).
///
/// To look like real light on a surface:
/// - it fades where the surface turns away, so the band slips over the edge rather than sitting
///   on it, and it's brightest across the middle, where it faces the viewer;
/// - the part it just passed stays lit a little longer (it moves down, so that's above it), while
///   its front edge stays crisp;
/// - its white core has faint warm and cool fringes, like a scanner's red, green and blue LEDs;
/// - the core shimmers very slightly, like light on a real surface;
/// - around the band the color glows brighter, as if lit from inside, and outside the dot
///   there's a soft bloom.
/// With the band off, the dot is just its color.
///
/// - size: the drawing's size; the dot is centered and smaller, to leave room for the bloom.
/// - radius: the dot's radius.
/// - base: the dot's color.
/// - angle: the plane's tilt in radians: -π/2 is the band at the top edge, 0 across the middle,
///   π/2 at the bottom edge.
/// - strength: how bright the band is, from 0 (off) to 1.
/// - bloom: how strong the glow outside the dot is.
/// - time: seconds, for the shimmer.
/// - headroom: how much brighter than white the band's core may be, on screens that can show it
///   (1 for none). The view is drawn in extended linear color, so colors come in linear and go out
///   linear; everything else is worked out in sRGB as usual, then converted back.
[[ stitchable ]] half4 statusLight(float2 position, half4 currentColor, float2 size, float radius,
                                   half4 base, float angle, float strength, float bloom, float time,
                                   float headroom) {
    float2 p = (position - size * 0.5) / radius;
    float dist = length(p);
    float3 albedo = pow(max(float3(base.rgb), 0.0), 1.0 / 2.2);
    // The part of the light above white, in linear values.
    float3 overWhite = float3(0.0);

    // Edge antialiasing, about one point wide.
    float coverage = clamp((1.0 - dist) * radius + 0.5, 0.0, 1.0);

    float3 fill = albedo;
    if (strength > 0.0 && dist < 1.0 + 1.0 / radius) {
        float2 q = p / max(dist, 1.0);
        float z = sqrt(max(0.0, 1.0 - dot(q, q)));
        // The point on the ball (screen y goes down, the ball's y goes up) and its distance to
        // the plane of light. The plane's normal points up, so the part already passed is d > 0.
        float3 n = float3(q.x, -q.y, z);
        float d = dot(n, float3(0.0, cos(angle), sin(angle)));

        // Less light where the surface turns away, gone at the edge; most where it faces us.
        float facing = smoothstep(0.0, 0.55, z) * mix(0.65, 1.0, z);

        // The core, with faint color fringes: red a little ahead, blue a little behind.
        const float coreWidth = 0.0035;
        float3 core = float3(exp(-pow(d + 0.035, 2.0) / coreWidth),
                             exp(-d * d / coreWidth),
                             exp(-pow(d - 0.035, 2.0) / coreWidth));
        core = mix(float3(core.g), core, 0.35);
        // Shimmer: fine noise that changes many times a second.
        float2 cell = floor(position * 1.5);
        float noise = fract(sin(dot(cell + floor(time * 24.0) * float2(7.13, 3.71), float2(12.9898, 78.233))) * 43758.5453);
        core *= 0.88 + 0.24 * noise;

        // The glow: short ahead of the band, a longer afterglow behind it.
        float spread = d > 0.0 ? 0.16 : 0.035;
        float halo = exp(-d * d / spread);

        // Light under the surface: the color itself, brighter and a bit warmer.
        float3 inner = mix(albedo, float3(0.85, 1.0, 0.6), 0.45);
        fill += strength * facing * (halo * 0.5 * inner + core * 1.15);
        fill = min(fill, float3(1.0));
        // On HDR screens the core shines brighter than white, like a real light.
        overWhite = strength * facing * core * (headroom - 1.0);
    }

    // Bloom: a soft glow around the dot next to the band's middle, fading as it reaches the edge.
    float outside = max(dist - 1.0, 0.0);
    float bandNearby = exp(-pow(p.y - sin(angle), 2.0) / 0.2) * cos(angle);
    float glowAlpha = bloom * strength * exp(-outside * outside * 30.0) * 0.6 * bandNearby * (1.0 - coverage);
    float3 glowColor = mix(albedo, float3(1.0), 0.35);

    float alpha = min(coverage + glowAlpha, 1.0);
    float3 color = fill * coverage + glowColor * glowAlpha;
    // Back to linear (premultiplied), then the light above white on top.
    float3 linearColor = pow(color / max(alpha, 1e-4), 2.2) * alpha + overWhite * coverage;
    return half4(half3(linearColor), half(alpha));
}
