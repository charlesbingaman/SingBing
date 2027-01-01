/// Compiled when first needed: Swift packages don't build .metal files here.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 screen;   // width, height in pixels, pixels per point, brightest allowed luminance
        float4 clock;    // drift, beat, beat power, lift
        float4 sound;    // kick, snare, loudness, highest brightness
        float4 voices;   // bass, vocals, 1 for linear output, strength
        float4 low, high; // eight bands
        float4 ground, field1, field2, accent; // linear light
    };
    struct Corner { float4 position [[position]]; };

    vertex Corner cover(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2 - 1, 0, 1) };
    }

    static float luminance(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }
    static float3 encode(float3 c) { return select(1.055 * pow(max(c, 0.0031308), 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
    static float3 decode(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

    // Never brighter than allowed, and with a little noise, so that OLED shows no steps in dark colors.
    static float4 finish(float3 c, float2 pixel, constant Uniforms &u) {
        c = max(c, 0);
        c *= min(1.0, u.screen.w / max(luminance(c), 1e-5));
        float3 shown = encode(c);
        float noise = hash(pixel + 0.5) + hash(pixel + 71.7) - 1;
        // Black stays off.
        shown += noise / 1023 * smoothstep(0.0, 0.02, max3(shown.r, shown.g, shown.b));
        return float4(u.voices.z > 0.5 ? decode(max(shown, 0)) : shown, 1);
    }
    static float band(constant Uniforms &u, int i) { return i < 4 ? u.low[i] : u.high[i - 4]; }

    // ---- Background: three very large soft shapes that drift, stretch and turn.

    static float shape(float2 p, float2 center, float angle, float2 reach) {
        float2 d = p - center;
        float s = sin(angle), c = cos(angle);
        d = float2(c * d.x + s * d.y, -s * d.x + c * d.y) / reach;
        float r = dot(d, d);
        return exp(-r * 1.15);
    }

    fragment float4 field(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.position.xy / u.screen.xy;
        float aspect = u.screen.x / u.screen.y, t = u.clock.x;
        float2 p = (uv - 0.5) * float2(aspect, 1);
        // The edges of the shapes bend, so that they never read as circles.
        p += 0.11 * float2(sin(p.y * 2.3 + t * 0.61), cos(p.x * 1.9 - t * 0.47));
        p += 0.05 * float2(sin(p.y * 4.7 - t * 0.83 + 1.3), cos(p.x * 4.1 + t * 0.71));
        float a = shape(p, float2(aspect * (-0.30 + 0.16 * sin(t * 0.50)), -0.22 + 0.16 * cos(t * 0.37)), t * 0.25 + 0.4,
                        float2(0.86 + 0.20 * sin(t * 0.43), 0.60 - 0.14 * sin(t * 0.43)));
        float b = shape(p, float2(aspect * (0.31 + 0.15 * cos(t * 0.41 + 1)), 0.16 + 0.19 * sin(t * 0.33)), -t * 0.21 - 0.5,
                        float2(0.62 + 0.15 * cos(t * 0.38), 0.84 - 0.18 * cos(t * 0.38)));
        float c = shape(p, float2(aspect * 0.27 * sin(t * 0.29 + 2.2), 0.24 * cos(t * 0.45 + 0.6)), t * 0.33,
                        float2(0.80 + 0.22 * sin(t * 0.52 + 1), 0.42 + 0.12 * cos(t * 0.52)));
        float glow = 0.78 + 0.22 * u.sound.z;
        float3 color = u.ground.rgb;
        color = mix(color, u.field1.rgb, a * 0.96 * glow);
        color = mix(color, u.field2.rgb, b * 0.88 * glow);
        color += u.accent.rgb * 0.045 * c * glow;
        color += u.field1.rgb * 0.22 * u.voices.x * smoothstep(0.45, 1.0, uv.y);
        color *= 1 + 0.06 * u.voices.y * shape(p, float2(0), 0, float2(0.7 * aspect, 0.6));
        color *= 1 + u.clock.w;
        return finish(color, in.position.xy, u);
    }

    // ---- Halftone: waves of dots from two wandering places over a second, finer layer.

    static float3 bright(float3 c) { return c / max(luminance(c), 0.02) * 0.20 + c * 0.4; }

    // Bends the plane, so that the waves roll like water and never read as a target or an eye.
    static float2 bend(float2 p, float t) {
        p += 0.15 * float2(sin(p.y * 3.1 + t * 0.9), cos(p.x * 2.7 - t * 0.7));
        return p + 0.07 * float2(sin(p.y * 6.3 - t * 1.1 + 1), cos(p.x * 5.2 + t * 0.8 + 2));
    }

    fragment float4 halftone(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 size = u.screen.xy, pixel = in.position.xy;
        float cell = clamp(size.x / 46, 9 * u.screen.z, 34 * u.screen.z);
        float aspect = size.x / size.y, t = u.clock.x, beat = u.clock.y, power = u.clock.z;
        float2 one = float2(0.5 + 0.3 * sin(t * 0.71), 0.5 + 0.25 * cos(t * 0.53));
        float2 two = float2(0.5 + 0.35 * cos(t * 0.43 + 2), 0.5 + 0.3 * sin(t * 0.79 + 1));
        float3 color = 0;

        // The fine layer, between the large dots, follows the high notes.
        float2 place = (floor(pixel / cell) + 0.5) * cell;
        {
            float2 corner = (floor(pixel / cell - 0.5) + 1) * cell, v = corner / size;
            float d = length((v - two) * float2(aspect, 1));
            int part = 4 + int(hash(floor(corner / cell)) * 3.99);
            float a = (0.5 + 0.5 * sin(d * 12 + t * 2.6)) * (0.16 + 0.30 * u.low.w) + 0.55 * band(u, part) * (0.5 + 0.5 * sin(v.y * 22 - t * 5));
            a = smoothstep(0.04, 1.0, a);
            float r = cell * 0.25 * sqrt(a);
            color += bright(u.field2.rgb) * (0.35 + 0.65 * a) * smoothstep(r + 0.7, r - 0.7, length(pixel - corner)) * step(0.6, r);
        }
        {
            float2 v = place / size;
            float2 from = bend((v - one) * float2(aspect, 1), t);
            float d = length(from * float2(0.72, 1.12)), e = length(bend((v - two) * float2(aspect, 1), t + 9) * float2(1.1, 0.75));
            float a = (0.5 + 0.5 * sin(d * 9 - t * 3.6)) * (0.18 + 0.42 * u.low.z) + 0.22 * u.low.y * (0.5 + 0.5 * sin(v.x * 9 + t * 2));
            // Each beat sends out a wave, from one place and then the other. Older ones travel on and fade.
            float ring = 0;
            for (int k = 0; k < 4; k++) {
                float age = fract(beat) + k;
                float strong = fmod(floor(beat) - k, 4) == 0 ? 1.0 : 0.72;
                float gap = ((fmod(floor(beat) - k + 4, 2) == 0 ? d : e) - age * 0.36 - 0.02) * (8.5 - age);
                ring += exp(-gap * gap) * strong * exp(-age * 0.62) * min(1.0, age * 6);
            }
            a += ring * power * 1.15;
            a += 0.22 * u.sound.y * (0.5 + 0.5 * sin(e * 14 + t));
            a = clamp(a, 0.0, 1.15);
            float r = cell * 0.47 * sqrt(min(a, 1.0));
            float3 dot = mix(bright(u.field1.rgb), u.accent.rgb, smoothstep(0.42, 0.85, a));
            dot *= 0.45 + 0.55 * min(a, 1.0) + (u.sound.w - 1) * smoothstep(0.9, 1.15, a);
            float shown = smoothstep(r + 0.7, r - 0.7, length(pixel - place)) * step(cell * 0.08, r);
            color = mix(color, dot, shown);
        }
        return finish(color, pixel, u);
    }

    // ---- Ribbons: seven bands of light, each with its own part of the music.

    fragment float4 ribbons(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.position.xy / u.screen.xy;
        float t = u.clock.x * 1.5, pixel = 1 / u.screen.y, aspect = u.screen.x / u.screen.y;
        float3 color = 0;
        float parts[7] = { max(u.low.x, u.sound.x), u.low.z, max(u.high.x, u.sound.y), u.low.y, u.high.z, u.low.w, u.high.y };
        for (int i = 0; i < 7; i++) {
            float e = parts[i], n = i, pace = 0.32 + 0.11 * n, x = uv.x;
            float a1 = x * 2.2 + n * 0.9 + t * pace, a2 = x * 5.1 - n * 1.3 + t * pace * 1.6, a3 = x * 9 + t * 1.3 + n;
            float middle = 0.5 + 0.29 * sin(a1) + 0.13 * sin(a2) + 0.035 * sin(a3);
            float slope = (0.29 * 2.2 * cos(a1) + 0.13 * 5.1 * cos(a2) + 0.035 * 9 * cos(a3)) / aspect;
            float swell = pow(0.5 + 0.5 * sin(x * (3 + n * 0.6) - t * (1.5 + 0.25 * n) + n * 2), 2);
            float half_ = (0.006 + 0.075 * e) * (0.25 + 0.75 * swell);
            float d = abs(uv.y - middle) / sqrt(1 + slope * slope);
            float3 first = i % 3 == 0 ? bright(u.field1.rgb) : i % 3 == 1 ? u.accent.rgb : bright(u.field2.rgb);
            float3 next = i % 3 == 0 ? u.accent.rgb : i % 3 == 1 ? bright(u.field2.rgb) : bright(u.field1.rgb);
            float3 hue = mix(first, next, smoothstep(0.15, 0.85, x + 0.15 * sin(t * 0.4 + n)));
            float body = smoothstep(half_ + pixel, half_ * 0.55, d);
            float halo = exp(-d * d / (half_ * half_ * 7 + 1e-5));
            // Brightest along one edge, like light on silk.
            float edge = exp(-pow((uv.y - middle + half_ * 0.8) / (pixel * 1.6 + half_ * 0.08), 2.0));
            float power = (0.14 + 0.86 * e) * (0.35 + 0.65 * swell);
            color += hue * (body * 0.55 + halo * 0.18) * power;
            color += mix(hue, float3(1), 0.55) * edge * power * (0.55 + (u.sound.w - 1) * e);
        }
        color = color / (1 + max(0.0, luminance(color) - 0.75 * u.sound.w) * 0.8);
        return finish(color, in.position.xy, u);
    }

    // ---- Contour: map lines around hills that wander, merge and split.

    fragment float4 contour(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.position.xy / u.screen.xy;
        float aspect = u.screen.x / u.screen.y, t = u.clock.x * 1.4;
        float3 hills[6] = {
            float3(0.5 + 0.40 * sin(t * 0.39), 0.5 + 0.34 * cos(t * 0.47), 0.85 + 0.45 * max(u.low.x, u.sound.x)),
            float3(0.5 + 0.42 * cos(t * 0.27 + 2), 0.5 + 0.32 * sin(t * 0.35 + 1), 0.65 + 0.55 * u.low.z),
            float3(0.5 + 0.44 * sin(t * 0.23 + 4), 0.5 + 0.36 * sin(t * 0.59 + 3), 0.55 + 0.6 * max(u.high.x, u.sound.y)),
            float3(0.5 + 0.38 * cos(t * 0.51 + 5), 0.5 + 0.38 * cos(t * 0.31 + 2), 0.45 + 0.6 * u.low.w),
            float3(0.5 + 0.34 * cos(t * 0.63 + 1), 0.5 + 0.38 * cos(t * 0.15 + 5), -0.55 - 0.3 * u.low.y),
            float3(0.5 + 0.44 * sin(t * 0.19 + 1), 0.5 + 0.40 * cos(t * 0.43 + 4), -0.40) };
        float reach[6] = { 0.22, 0.28, 0.18, 0.24, 0.25, 0.20 };
        float f = 0.16 * sin(uv.x * 5 * aspect / 1.6 + t * 0.6) * cos(uv.y * 4 - t * 0.45) + 0.03 * u.high.z * sin(uv.x * 19 + uv.y * 13 + t * 4);
        float warm = 0, cool = 0;
        for (int i = 0; i < 6; i++) {
            float2 d = (uv - hills[i].xy) * float2(aspect, 1);
            float g = hills[i].z * exp(-dot(d, d) / (2 * reach[i] * reach[i]));
            f += g;
            if (i == 0 || i == 2) { warm += max(g, 0.0); } else { cool += max(g, 0.0); }
        }
        float3 color = (u.field1.rgb * warm + u.field2.rgb * cool) * 0.34;
        float n = (f + 0.42 - 0.05 * sin(t * 0.9)) / 0.135, level = round(n);
        float away = abs(n - level) / max(fwidth(n), 1e-4);
        bool strong = int(level + 30) % 3 == 2;
        float width = (strong ? 1.5 : 0.7) * u.screen.z;
        // Where the ground is almost flat a line would spread into a patch, so it fades there.
        float line = smoothstep(width + 0.7, width - 0.7, away) * smoothstep(0.0015, 0.005, fwidth(n) * u.screen.z);
        float height = smoothstep(-0.2, 1.2, f);
        float3 ink = strong ? u.accent.rgb * (0.55 + 0.45 * height + (u.sound.w - 1) * smoothstep(0.9, 1.5, f)) : mix(bright(u.field2.rgb), float3(0.85), 0.5) * (0.22 + 0.5 * height);
        color = mix(color, ink, line);
        return finish(color, in.position.xy, u);
    }
    """
}
