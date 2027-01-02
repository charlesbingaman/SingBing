/// Compiled when first needed: Swift packages don't build .metal files here.
enum Shaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4 screen;   // width, height in pixels, pixels per point, brightest allowed luminance
        float4 clock;    // drift, beat, beat power, lift
        float4 sound;    // kick, snare, loudness, highest brightness
        float4 voices;   // bass, vocals, 1 for linear output, chosen strength
        float4 low, high; // eight bands
        float4 more;     // kind of music, arrangement, 1 behind text and 2 on its own, swell of the bar
        float4 ground; // linear light, and how hard the low notes hit now
        float4 field1, field2, accent; // linear light
    };
    struct Corner { float4 position [[position]]; };

    vertex Corner cover(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2 - 1, 0, 1) };
    }

    // How hard the music may hit at the chosen energy, 1 when vivid.
    static float force(constant Uniforms &u) { return min(1.0, pow(u.voices.w / 0.9, 1.3)); }
    static float luminance(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }
    static float3 encode(float3 c) { return select(1.055 * pow(max(c, 0.0031308), 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
    static float3 decode(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

    // The screen's colors reach further than sRGB. In HDR the picture is worked out in them.
    static float3 wide(float3 c) { return float3(dot(c, float3(0.8225, 0.1775, 0)), dot(c, float3(0.0332, 0.9668, 0)), dot(c, float3(0.0171, 0.0724, 0.9105))); }
    static float3 narrow(float3 c) { return float3(dot(c, float3(1.2249, -0.2249, 0)), dot(c, float3(-0.0421, 1.0421, 0)), dot(c, float3(-0.0196, -0.0786, 1.0982))); }

    // Never brighter than allowed, and with a little noise, so that OLED shows no steps in dark colors.
    static float4 finish(float3 c, float2 pixel, constant Uniforms &u) {
        float most = u.screen.w;
        bool linear = u.voices.z > 0.5;
        if (u.more.z > 1.5) {
            // On its own: as vivid as the screen can show. Highlights bend towards its brightest light and never clip.
            if (linear) { c = wide(mix(float3(luminance(c)), c, 1.22)); }
            c = max(c, 0);
            float top = max3(c.r, c.g, c.b), knee = most * 0.85;
            float bent = top < knee ? top : knee + (most - knee) * (1 - exp((knee - top) / (most - knee)));
            c *= bent / max(top, 1e-5);
            c = mix(c, float3(bent), 0.25 * smoothstep(most, most * 3, top));
        } else {
            c = max(c, 0);
            // Behind text the light is pressed together, not cut off, so that bright and dark parts stay apart.
            float light = luminance(c) / most;
            float soft = light < 0.55 ? light : 0.55 + 0.45 * (1 - exp((0.55 - light) / 0.45));
            c *= u.more.z > 0.5 ? 1 / (1 + light) : soft / max(light, 1e-5);
        }
        float3 shown = encode(c);
        float noise = hash(pixel + 0.5) + hash(pixel + 71.7) - 1;
        // Black stays off.
        shown += noise * 1.5 / 1023 * smoothstep(0.0, 0.003, max3(shown.r, shown.g, shown.b));
        if (!linear) { return float4(shown, 1); }
        c = decode(max(shown, 0));
        return float4(u.more.z > 1.5 ? narrow(c) : c, 1);
    }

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
        float aspect = u.screen.x / u.screen.y, t = u.clock.x + u.more.y, amount = u.voices.w;
        float2 p = (uv - 0.5) * float2(aspect, 1);
        float2 q = p * mix(0.75, 1.3, u.more.x);
        // The edges of the shapes bend, so that they never read as circles.
        float far = max(0.1, 1.7 * amount - 0.28);
        q += (0.05 + 0.11 * amount) * float2(sin(q.y * 2.3 + t * 0.61), cos(q.x * 1.9 - t * 0.47));
        q += 0.05 * float2(sin(q.y * 4.7 - t * 0.83 + 1.3), cos(q.x * 4.1 + t * 0.71));
        // Loud parts fill the page, quiet ones draw back. Beats widen a whole shape a little, never its brightness.
        float size = 0.82 + 0.34 * u.sound.z;
        float2 grow = size * (1 + u.more.w + 0.04 * float2(u.sound.x, u.sound.y));
        float a = shape(q, float2(aspect * (-0.30 + 0.17 * far * sin(t * 0.50)), -0.22 + 0.17 * far * cos(t * 0.37)), t * 0.25 + 0.4,
                        grow.x * float2(0.86 + 0.20 * sin(t * 0.43), 0.60 - 0.14 * sin(t * 0.43)));
        float b = shape(q, float2(aspect * (0.31 + 0.16 * far * cos(t * 0.41 + 1)), 0.16 + 0.20 * far * sin(t * 0.33)), -t * 0.21 - 0.5,
                        grow.y * float2(0.62 + 0.15 * cos(t * 0.38), 0.84 - 0.18 * cos(t * 0.38)));
        float c = shape(q, float2(aspect * 0.27 * sin(t * 0.29 + 2.2), 0.24 * cos(t * 0.45 + 0.6)), t * 0.33,
                        size * float2(0.80 + 0.22 * sin(t * 0.52 + 1), 0.42 + 0.12 * cos(t * 0.52)));
        // Without a tint the land between the shapes is off. With it they reach further, over a deep tone of the cover.
        float tint = saturate(luminance(u.ground.rgb) / 0.0018);
        a = mix(smoothstep(0.30, 1.06, a), a, tint);
        b = mix(smoothstep(0.30, 1.06, b), b, tint);
        float there = mix(saturate(1.4 * max(a, b)), 1.0, tint);
        float glow = 0.80 + 0.32 * u.sound.z;
        float3 color = u.ground.rgb * 8;
        color = mix(color, u.field1.rgb, a * 0.96);
        color = mix(color, u.field2.rgb, b * 0.92);
        color += u.accent.rgb * (0.02 + 0.07 * amount) * c * there;
        color += mix(u.field1.rgb, u.accent.rgb, 0.25) * 0.55 * amount * u.voices.x * smoothstep(0.35, 1.05, uv.y) * there;
        color += u.accent.rgb * 0.12 * amount * u.voices.y * shape(q, float2(0), t * 0.2, float2(0.55 * aspect, 0.34)) * there;
        // Wide, faint folds, like light on cloth.
        float fold = sin(dot(q, float2(cos(t * 0.17), sin(t * 0.17))) * 7 + 3.2 * a - 2.6 * b + t * 0.9);
        color *= 1 + (0.05 + 0.13 * amount) * fold * (0.4 + 0.6 * max(a, b));
        color *= (0.55 + 0.82 * amount) * glow * (1 + u.clock.w);
        return finish(color, in.position.xy, u);
    }

    // ---- Halftone: waves of dots from two wandering places over a second, finer layer.

    static float3 bright(float3 c) { return c / max(luminance(c), 0.02) * 0.20 + c * 0.4; }

    // The same light with more color, so that a loud page never turns pale.
    static float3 rich(float3 c) { float l = luminance(c); return max(float3(0), l + (c - l) * 1.55); }

    // Bends the plane, so that the waves roll like water and never read as a target or an eye.
    static float2 bend(float2 p, float t) {
        p += 0.15 * float2(sin(p.y * 3.1 + t * 0.9), cos(p.x * 2.7 - t * 0.7));
        return p + 0.07 * float2(sin(p.y * 6.3 - t * 1.1 + 1), cos(p.x * 5.2 + t * 0.8 + 2));
    }

    // Quiet places go out altogether, bright ones stay as they are.
    static float quiet(float a, float cut) { return max(0.0, a - cut * (1 - smoothstep(0.1, 0.75, a))); }

    // One dot of a print: sharp at the edge, a little lighter in the middle. y is how much of the pixel it covers.
    static float2 spot(float away, float r) { return float2(1.12 - 0.30 * (away * away) / max(r * r, 1.0), smoothstep(r + 0.6, r - 0.6, away)); }

    fragment float4 halftone(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 size = u.screen.xy, pixel = in.position.xy;
        float cell = clamp(size.x / 150, 5 * u.screen.z, 11.5 * u.screen.z);
        float aspect = size.x / size.y, t = u.clock.x, beat = u.clock.y, power = u.clock.z, amount = u.voices.w, place_ = t + u.more.y;
        float tight = mix(0.75, 1.3, u.more.x), swing = ((0.82 + 0.40 * amount) * (0.78 + 0.35 * u.sound.z) + u.more.w) * (1 - 0.25 * force(u) + 0.42 * u.ground.w);
        // Calm has little light, so less of it goes out.
        float empty = mix(0.35, 1.0, smoothstep(0.30, 0.55, amount));
        // The harder the music may hit, the more of the page stays black and the sooner a dot stops growing.
        // The loudest dots get brighter, never so wide that they touch.
        float hard = smoothstep(0.55, 0.9, amount), low = 0.06 * hard, widest = mix(0.48, 0.35, hard);
        // Calm is quiet but never invisible: more dots, and already in the accent.
        float calm = smoothstep(0.0, 0.35, amount) * (1 - smoothstep(0.35, 0.55, amount));
        swing *= 1 + 0.35 * calm;
        float2 one = float2(0.5 + 0.34 * sin(place_ * 0.71), 0.5 + 0.28 * cos(place_ * 0.53));
        float2 two = float2(0.5 + 0.38 * cos(place_ * 0.43 + 2), 0.5 + 0.32 * sin(place_ * 0.79 + 1));
        float3 color = u.ground.rgb;

        // The fine layer, between the large dots, follows the high notes.
        {
            float2 corner = (floor(pixel / cell - 0.5) + 1) * cell, v = corner / size;
            float d = length((v - two) * float2(aspect, 1));
            // The high notes lie in soft places that flow into each other, each with its own part.
            float2 w = bend(v * float2(aspect, 1), t + 4);
            float4 parts = pow(0.5 + 0.5 * sin(float4(w.x * 3.1, w.y * 4.3, w.x * 2.3 + w.y * 3.7, w.y * 2.9 - w.x * 3.9) + float4(0, 2, 4, 1) + t * 0.5), 3);
            float high = dot(parts, u.high) / (0.35 + dot(parts, float4(1)));
            float a = (0.5 + 0.5 * sin(d * 12 * tight + t * 1.4)) * (0.16 + 0.30 * u.low.w) + 0.55 * high * (0.6 + 0.4 * sin(w.y * 9 - t * 1.6));
            a = smoothstep(0.04, 1.0, quiet(max(0.0, a - 0.6 * low) * swing, 0.20 * empty));
            float r = cell * mix(0.25, 0.20, hard) * sqrt(a);
            float2 s = spot(length(pixel - corner), r);
            color = mix(color, bright(u.field2.rgb) * (0.35 + 0.75 * a) * s.x, s.y * step(0.6, r));
        }
        {
            float2 center = (floor(pixel / cell) + 0.5) * cell, v = center / size;
            float2 from = bend((v - one) * float2(aspect, 1), t);
            float d = length(from * float2(0.72, 1.12)), e = length(bend((v - two) * float2(aspect, 1), t + 9) * float2(1.1, 0.75));
            float a = (0.5 + 0.5 * sin(d * 9 * tight - t * 2.0)) * (0.18 + 0.42 * u.low.z) + 0.22 * u.low.y * (0.5 + 0.5 * sin(v.x * 9 + t * 1.3));
            // Small ripples ride on the large waves. They need the fine dots to be seen.
            a += 0.10 * (0.3 + u.high.y) * sin(d * 31 * tight - t * 2.4) * sin(e * 23 - t * 1.3);
            // Every second beat sends out a wave, always from the same place, so the eye can follow it all the way.
            float ring = 0, pair = beat * 0.5;
            for (int k = 0; k < 3; k++) {
                float age = fract(pair) + k, strong = fmod(floor(pair) - k + 4, 2) == 0 ? 1.0 : 0.75;
                float gap = (d - age * 0.46) * (6.5 - age);
                ring += exp(-gap * gap) * strong * exp(-age * 0.8) * smoothstep(0.0, 0.22, age) * (1 - smoothstep(2.0, 3.0, age));
            }
            // A long arc that sweeps across, not a closed circle.
            float arc = dot(from / (d + 0.10), float2(cos(t * 0.3), sin(t * 0.3)));
            a += ring * power * 1.05 * smoothstep(-0.55, 0.65, arc);
            a += 0.22 * u.sound.y * (0.5 + 0.5 * sin(e * 14 + t));
            a = clamp(quiet(max(0.0, a - low) * swing, 0.24 * empty), 0.0, 1.25);
            float r = cell * widest * sqrt(min(a, 1.0));
            float3 ink = mix(bright(u.field1.rgb), u.more.z > 1.5 ? rich(u.accent.rgb) : u.accent.rgb, smoothstep(0.38 - 0.22 * calm, 0.85 - 0.19 * calm, a));
            ink *= (0.55 + 0.45 * min(a, 1.0) + 2.0 * hard * a * min(1.0, u.sound.w - 1)) * (0.75 + 0.45 * amount) * (1 + 0.32 * calm);
            float away = length(pixel - center);
            float2 s = spot(away, r);
            // The brightest dots burn in the middle: much light from few pixels.
            ink *= 1 + (u.sound.w - 1) * smoothstep(0.7, 1.2, a) * exp(-3.0 * away * away / max(r * r, 1.0)) * (0.7 + 0.3 * u.sound.x);
            color = mix(color, ink * s.x, s.y * smoothstep(0.02, 0.10, r / cell));
        }
        return finish(color, pixel, u);
    }

    // ---- Ribbons: eight silk bands that twist, each with its own part of the music.

    // All of a band's curves depend only on the column, so they are worked out once per column and not per pixel.
    struct Column { float4 form [[color(0)]]; float4 light [[color(1)]]; };

    fragment Column columns(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float x = in.position.x / u.screen.x;
        int i = int(in.position.y);
        float t = u.clock.x * 1.5 + u.more.y, aspect = u.screen.x / u.screen.y, amount = u.voices.w;
        float tight = mix(0.8, 1.25, u.more.x), swing = (0.5 + 0.91 * amount) * (0.7 + 0.6 * u.sound.z);
        float parts[8] = { max(u.low.x, u.sound.x), u.low.z, max(u.high.x, u.sound.y), u.low.y, u.high.z, u.low.w, u.high.y, u.high.w };
        float e = parts[i], n = i, pace = 0.32 + 0.11 * n;
        float a1 = x * 2.2 * tight + n * 0.9 + t * pace, a2 = x * 5.1 * tight - n * 1.3 + t * pace * 1.6, a3 = x * 9 + t * 0.9 + n;
        float tall = (0.75 + 0.45 * amount) * (1 + 0.07 * u.ground.w), h3 = 0.02 + 0.03 * e;
        float middle = 0.5 + tall * (0.29 * sin(a1) + 0.13 * sin(a2)) + h3 * sin(a3);
        float slope = (tall * tight * (0.29 * 2.2 * cos(a1) + 0.13 * 5.1 * cos(a2)) + h3 * 9 * cos(a3)) / aspect;
        float swell = pow(0.5 + 0.5 * sin(x * (3 + n * 0.6) - t * (0.9 + 0.12 * n) + n * 2), 2);
        float wide = (0.008 + 0.085 * e * swing) * (0.30 + 0.70 * swell) * (1 + 2 * u.more.w) * (1 - 0.5 * force(u) + 1.1 * u.ground.w);
        // The band turns around its own length: wide, then thin, then its other side.
        float twist = x * (2.4 + 0.5 * n) * tight - t * (0.55 + 0.08 * n) + n * 1.7, face = cos(twist);
        float power = (0.16 + 0.84 * e) * (0.35 + 0.65 * swell) * (0.5 + 0.91 * amount) * (1 - 0.5 * force(u) + 1.0 * u.ground.w);
        float blend = smoothstep(0.15, 0.85, x + 0.15 * sin(t * 0.4 + n));
        // The sign of the width says which side is seen.
        float turned = smoothstep(-0.12, 0.12, face);
        return { float4(middle, 1 / sqrt(1 + slope * slope), wide, wide * (0.10 + 0.90 * abs(face))),
                 float4(fmod(twist * 2, 2 * M_PI_F), 2.5 * sin(x * 7 + n + t * 0.5), power, floor(blend * 255) + turned * 0.999) };
    }

    fragment float4 ribbons(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], texture2d<float> form [[texture(0)]], texture2d<float> light [[texture(1)]]) {
        float y = in.position.y / u.screen.y, pixel = 1 / u.screen.y, point = pixel * u.screen.z;
        float parts[8] = { max(u.low.x, u.sound.x), u.low.z, max(u.high.x, u.sound.y), u.low.y, u.high.z, u.low.w, u.high.y, u.high.w };
        float3 color = u.ground.rgb, inks[3] = { bright(u.field1.rgb), u.accent.rgb, bright(u.field2.rgb) };
        for (int i = 0; i < 8; i++) {
            uint2 place = uint2(uint(in.position.x), i);
            float4 f = form.read(place);
            float off = (y - f.x) * f.y, past = (abs(off) - f.w) / point;
            // The light stays at the edge, within a few points. Beyond it the pixels are off.
            if (past > 6) { continue; }
            float4 l = light.read(place);
            float half_ = f.w, across = off / half_, power = l.z;
            float3 next = inks[(i + 1) % 3], glow = mix(inks[i % 3], next, floor(l.w) / 255);
            color += glow * 0.16 * power * exp(-max(past, 0.0) * 0.7) * smoothstep(6.0, 3.0, past) * step(0.0, past);
            if (abs(off) > half_ + 4 * pixel) { continue; }
            float3 hue = mix(mix(glow, next, 0.7) * 0.6, glow, fract(l.w) / 0.999);
            float aa = pixel / half_, inside = smoothstep(1 + aa, 1 - aa, abs(across));
            // Threads, only where there are enough pixels to draw them.
            float count = 16, room = 2 * half_ / pixel / count;
            float silk = 0.5 + 0.5 * cos(across * count * M_PI_F + l.y);
            silk = mix(0.4, silk * silk, smoothstep(2.5, 6.0, room));
            // Light that slides over the silk as it turns.
            float sheen = 0.5 + 0.5 * cos(across * 1.5 - l.x + 0.6);
            sheen = sheen * sheen * sheen; sheen *= sheen;
            float rim = (abs(off) - half_) / (pixel * 1.2), edge = exp(-rim * rim) * (off < 0 ? 1.0 : 0.45);
            color += hue * inside * (0.16 + 0.50 * silk + 0.55 * sheen * (1 + (u.sound.w - 1) * 0.9 * silk)) * power;
            color += mix(hue, float3(1), 0.55) * (edge * 0.8 + inside * sheen * silk * 0.25) * power * (1 + (u.sound.w - 1) * (0.7 + 0.9 * parts[i]));
        }
        return finish(color, in.position.xy, u);
    }

    // ---- Contour: map lines around hills that wander, merge and split.

    fragment float4 contour(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 uv = in.position.xy / u.screen.xy;
        float aspect = u.screen.x / u.screen.y, t = u.clock.x * 1.4 + u.more.y, amount = u.voices.w;
        float swing = (0.55 + 0.82 * amount) * (0.75 + 0.5 * u.sound.z) * (1 + u.more.w) * (1 - 0.15 * force(u) + 0.40 * u.ground.w), tight = mix(1.2, 0.85, u.more.x);
        float2 q = float2(uv.x * aspect, uv.y);
        float3 hills[6] = {
            float3(0.5 + 0.40 * sin(t * 0.39), 0.5 + 0.34 * cos(t * 0.47), 0.75 + 0.55 * max(u.low.x, u.sound.x)),
            float3(0.5 + 0.42 * cos(t * 0.27 + 2), 0.5 + 0.32 * sin(t * 0.35 + 1), 0.60 + 0.65 * u.low.z),
            float3(0.5 + 0.44 * sin(t * 0.23 + 4), 0.5 + 0.36 * sin(t * 0.59 + 3), 0.50 + 0.70 * max(u.high.x, u.sound.y)),
            float3(0.5 + 0.38 * cos(t * 0.51 + 5), 0.5 + 0.38 * cos(t * 0.31 + 2), 0.40 + 0.70 * u.low.w),
            float3(0.5 + 0.34 * cos(t * 0.63 + 1), 0.5 + 0.38 * cos(t * 0.15 + 5), -0.55 - 0.35 * u.low.y),
            float3(0.5 + 0.44 * sin(t * 0.19 + 1), 0.5 + 0.40 * cos(t * 0.43 + 4), -0.40) };
        float reach[6] = { 0.22, 0.28, 0.18, 0.24, 0.25, 0.20 };
        // The slope is worked out beside the height, so the lines are smooth to a part of a pixel.
        float2 w = float2(q.x * 3.1 + t * 0.6, q.y * 4 - t * 0.45);
        float f = 0.16 * sin(w.x) * cos(w.y);
        float2 slope = 0.16 * float2(3.1 * cos(w.x) * cos(w.y), -4 * sin(w.x) * sin(w.y));
        float ripple = (0.006 + 0.026 * u.high.z) * amount, r1 = q.x * 11.9 + q.y * 13 + t * 1.8, r2 = q.x * 17 - q.y * 9 - t * 1.4;
        f += ripple * (sin(r1) + sin(r2));
        slope += ripple * (cos(r1) * float2(11.9, 13) + cos(r2) * float2(17, -9));
        float warm = 0, cool = 0;
        for (int i = 0; i < 6; i++) {
            float2 d = q - hills[i].xy * float2(aspect, 1);
            float wide = reach[i] * tight, g = swing * hills[i].z * exp(-dot(d, d) / (2 * wide * wide));
            f += g;
            slope -= d / (wide * wide) * g;
            // The color lies on the hills only. The land between them is black. Hills that the music raises
            // are wider too, so there the color begins higher up and grows faster.
            float lie = max(0.0, g - 0.21 - 0.32 * force(u) - 0.42 * smoothstep(0.55, 0.9, amount)) * (1.25 + 0.35 * force(u) + 0.25 * smoothstep(0.55, 0.9, amount));
            if (i == 0 || i == 2) { warm += lie; } else { cool += lie; }
        }
        // Relief: a low lamp that wanders around the land.
        float height = smoothstep(-0.2, 1.3, f), high = smoothstep(0.25, 0.9, f);
        float3 normal = normalize(float3(-slope * 0.22, 1)), lamp = normalize(float3(cos(t * 0.13 + 4), sin(t * 0.13 + 4), 0.9));
        float lit = max(0.0, dot(normal, lamp));
        float3 color = u.ground.rgb + (u.field1.rgb * warm + u.field2.rgb * cool) * (0.12 + 0.75 * lit * lit);
        // Strong music lifts the hills, not the light that lies on them: that stays a glow under the lines.
        float under = luminance(color), limit = mix(1.0, 0.35, smoothstep(0.55, 0.9, amount)) * luminance(u.accent.rgb);
        color *= limit / (limit + under * smoothstep(0.55, 0.9, amount));
        color += u.accent.rgb * 0.10 * amount * pow(lit, 8) * high;
        // A glint where the lamp meets the slope.
        color += u.accent.rgb * 0.30 * (u.sound.w - 1) * amount * pow(lit, 60) * high;
        // Light too faint to see would only keep an OLED screen's points on.
        color = max(float3(0), color - 0.0008);

        float n = (f + 0.42 - 0.05 * sin(t * 0.9)) / 0.082, level = round(n), steep = length(slope) / 0.082 / u.screen.y;
        float away = abs(n - level) / max(steep, 1e-5);
        bool strong = int(level + 50) % 5 == 0;
        float width = (strong ? 1.0 : 0.72) * u.screen.z;
        // Where the ground is almost flat a line would spread into a patch, so it fades there.
        float line = smoothstep(width + 0.6, width - 0.6, away) * smoothstep(0.002, 0.007, steep * u.screen.z);
        float3 ink = strong ? u.accent.rgb * (0.50 + 0.55 * height + (u.sound.w - 1) * smoothstep(0.55, 1.4, f) * (0.7 + 0.3 * u.sound.x))
                            : mix(bright(u.field2.rgb), u.accent.rgb, height) * (0.20 + 0.55 * height + 0.25 * lit);
        color = mix(color, ink, line);
        return finish(color, in.position.xy, u);
    }

    // ---- Strings: only the strings and the ball are drawn. Every other pixel stays off.

    struct Strand { float4 position [[position]]; float away; float light; float across; float half_; };

    // string: offset, height, reach, light. Everything in parts of the width.
    static float2 along(float4 string, float rest, float v, float tall, float hair, float t, float n) {
        float y = v * tall, d = (y - string.y) / string.z, ends = sin(M_PI_F * v);
        return float2(rest + ends * (string.x * exp(-0.5 * d * d) + hair * sin(v * 5 + t * 0.5 + n)), y);
    }

    vertex Strand strand(uint id [[vertex_id]], uint number [[instance_id]], constant Uniforms &u [[buffer(0)]], constant float4 *strings [[buffer(1)]], constant float4 *ball [[buffer(2)]]) {
        uint i = number;
        float4 string = strings[i];
        float rest = (i + 0.5) / ball[3].w, tall = u.screen.y / u.screen.x, point = u.screen.z / u.screen.x, v = float(id / 2) / 127;
        float2 here = along(string, rest, v, tall, 1.2 * point, ball[1].w, i), next = along(string, rest, v + 0.002, tall, 1.2 * point, ball[1].w, i);
        float2 way = normalize(next - here), side = float2(way.y, -way.x);
        float half_ = (0.6 + 0.7 * string.w) * u.screen.z, wide = half_ + 1 + 3 * u.screen.z * step(0.3, string.w), turn = id & 1 ? 1 : -1;
        float2 at = here + side * turn * wide / u.screen.x;
        return { float4(at.x * 2 - 1, 1 - at.y / tall * 2, 0, 1), turn * wide, string.w, rest, half_ };
    }

    fragment float4 strand_ink(Strand in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float away = abs(in.away), e = saturate(in.light), cover = smoothstep(in.half_ + 0.6, in.half_ - 0.6, away);
        // A ringing string has a little light beside it, never more than three points.
        float glow = 0.13 * smoothstep(0.3, 0.8, e) * exp(-max(0.0, away - in.half_) / u.screen.z) * smoothstep(in.half_ + 3 * u.screen.z, in.half_, away);
        float3 ink = mix(bright(mix(u.field2.rgb, u.field1.rgb, in.across)), u.accent.rgb, smoothstep(0.05, 0.7, e));
        // At rest as bright as the energy says, in the scheme's color: 6, 8, 10 and 14 % of white's light at the four stops.
        float x = u.voices.w, rests = x < 0.55 ? 0.06 + 0.073 * x : 0.10 + 0.114 * (x - 0.55);
        ink = mix(ink / max(luminance(ink), 0.02) * rests, ink * 1.05 * (0.55 + 0.82 * x), smoothstep(0.0, 0.6, e));
        if (u.more.z > 1.5) {
            // Just touched: a thin white core, far brighter than white where the screen can show it.
            float hot = saturate((e - 0.5) * 1.8) * smoothstep(0.5 * u.screen.z + 0.6, 0.5 * u.screen.z - 0.6, away);
            ink = mix(ink, float3(u.sound.w), hot);
        }
        return float4(finish(ink, in.position.xy, u).rgb, saturate(cover + glow));
    }

    struct Round { float4 position [[position]]; float2 at; };

    vertex Round ball_corner(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]], constant float4 *ball [[buffer(2)]]) {
        float2 corner = float2(id & 1 ? 1 : -1, id & 2 ? 1 : -1) * (ball[0].z + 3 * u.screen.z);
        float2 at = (ball[0].xy + corner) / u.screen.xy;
        return { float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1), corner };
    }

    // ball: 0 is place and radius in pixels and the beat, 1 to 3 the directions of its own axes.
    fragment float4 ball_ink(Round in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *ball [[buffer(2)]]) {
        float r = ball[0].z, far = length(in.at), cover = smoothstep(r + 0.7, r - 0.7, far);
        float2 p = in.at / max(r, max(far, 1.0));
        float z = sqrt(max(0.0, 1 - dot(p, p)));
        float3 normal = float3(p, z);
        // Three dark bands run all the way round it.
        float high = dot(normal, ball[2].xyz), soft = max(1e-4, length(ball[2].xy - ball[2].z * p / max(z, 0.12)) / r) * 0.8;
        float gap = max(0.11 - abs(high), 0.075 - abs(abs(high) - 0.6)), band = smoothstep(-soft, soft, gap);
        float lit = max(0.0, dot(normal, normalize(float3(-0.45, -0.55, 0.7)))), shade = pow(0.28 + 0.74 * lit, 2.2);
        float shine = pow(max(0.0, dot(normal, normalize(float3(-0.38, -0.47, 0.8)))), 48.0);
        bool alone = u.more.z > 1.5;
        float flash = alone ? ball[0].w : 0;
        float3 body = mix(u.accent.rgb * (0.75 + 0.45 * u.voices.w), float3(u.sound.w), flash * flash);
        float3 color = mix(body, u.accent.rgb * 0.02, band) * shade;
        color += (alone ? u.sound.w : 0.3) * shine * 0.7 * (1 - band);
        // A black rim of two points parts it from the strings behind.
        float rim = smoothstep(r + 2 * u.screen.z + 0.7, r + 2 * u.screen.z - 0.7, far);
        float3 shown = finish(color, in.position.xy, u).rgb, ground = 0;
        return float4(mix(ground, shown, cover), rim);
    }
    """
}
