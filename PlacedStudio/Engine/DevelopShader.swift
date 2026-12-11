enum DevelopShader {
    static let functionName = "develop"

    static let source = """
    #include <metal_stdlib>

    using namespace metal;

    struct DevelopParameters {
        float4 tone;
        float4 balance;
        float4 color;
        float4 hueLow;
        float4 hueHigh;
        float4 saturationLow;
        float4 saturationHigh;
        float4 luminanceLow;
        float4 luminanceHigh;
        int2 inputOffset;
    };

    static float3 signedCbrt(float3 value) {
        return sign(value) * pow(abs(value), float3(1.0 / 3.0));
    }

    static float3 linearToOklab(float3 rgb) {
        float3 lms = float3(
            0.4122214708 * rgb.r + 0.5363325363 * rgb.g + 0.0514459929 * rgb.b,
            0.2119034982 * rgb.r + 0.6806995451 * rgb.g + 0.1073969566 * rgb.b,
            0.0883024619 * rgb.r + 0.2817188376 * rgb.g + 0.6299787005 * rgb.b);
        float3 root = signedCbrt(lms);
        return float3(
            0.2104542553 * root.x + 0.7936177850 * root.y - 0.0040720468 * root.z,
            1.9779984951 * root.x - 2.4285922050 * root.y + 0.4505937099 * root.z,
            0.0259040371 * root.x + 0.7827717662 * root.y - 0.8086757660 * root.z);
    }

    static float3 oklabToLinear(float3 lab) {
        float3 root = float3(
            lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z,
            lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z,
            lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z);
        float3 lms = root * root * root;
        return float3(
            4.0767416621 * lms.x - 3.3077115913 * lms.y + 0.2309699292 * lms.z,
            -1.2684380046 * lms.x + 2.6097574011 * lms.y - 0.3413193965 * lms.z,
            -0.0041960863 * lms.x - 0.7034186147 * lms.y + 1.7076147010 * lms.z);
    }

    static float minComponent(float3 value) {
        return min(value.r, min(value.g, value.b));
    }

    static float3 whiteBalance(float3 rgb, float temperature, float tint) {
        float3 gain = float3(exp2(0.35 * temperature), exp2(-0.3 * tint), exp2(-0.35 * temperature));
        return rgb * gain / dot(gain, float3(0.2126, 0.7152, 0.0722));
    }

    static float bump(float value, float center, float width) {
        float distance = (value - center) / width;
        return exp(-distance * distance);
    }

    static float contrastCurve(float lightness, float amount) {
        if (amount == 0.0 || lightness <= 0.0 || lightness >= 1.0) {
            return lightness;
        }
        float exponent = amount > 0.0 ? 1.0 + 0.8 * amount : 1.0 + 0.5 * amount;
        if (lightness < 0.5) {
            return 0.5 * pow(lightness / 0.5, exponent);
        }
        return 1.0 - 0.5 * pow((1.0 - lightness) / 0.5, exponent);
    }

    static float toneLightness(float lightness, float4 tone, float4 balance) {
        float result = contrastCurve(lightness, tone.y);
        result += 0.14 * tone.z * bump(result, 0.8, 0.18);
        result += 0.14 * tone.w * bump(result, 0.28, 0.16);
        result += 0.10 * balance.x * smoothstep(0.55, 1.0, result);
        result += 0.08 * balance.y * (1.0 - smoothstep(0.0, 0.35, result));
        return max(result, 0.0);
    }

    static float3 withLightness(float3 lab, float lightness) {
        float ratio = lightness / max(lab.x, 0.0001);
        float chromaRatio = ratio < 1.0 ? ratio : min(sqrt(ratio), 2.0);
        return float3(lightness, lab.yz * chromaRatio);
    }

    static float3 bandShift(float hue, constant DevelopParameters &parameters) {
        const float centers[8] = {29.23, 52.78, 109.77, 130.0, 194.77, 264.05, 293.77, 328.36};
        const float3 shifts[8] = {
            float3(parameters.hueLow.x, parameters.saturationLow.x, parameters.luminanceLow.x),
            float3(parameters.hueLow.y, parameters.saturationLow.y, parameters.luminanceLow.y),
            float3(parameters.hueLow.z, parameters.saturationLow.z, parameters.luminanceLow.z),
            float3(parameters.hueLow.w, parameters.saturationLow.w, parameters.luminanceLow.w),
            float3(parameters.hueHigh.x, parameters.saturationHigh.x, parameters.luminanceHigh.x),
            float3(parameters.hueHigh.y, parameters.saturationHigh.y, parameters.luminanceHigh.y),
            float3(parameters.hueHigh.z, parameters.saturationHigh.z, parameters.luminanceHigh.z),
            float3(parameters.hueHigh.w, parameters.saturationHigh.w, parameters.luminanceHigh.w)
        };
        const float2 transitions[8] = {
            float2(0.25, 0.2), float2(0.5, 0.5), float2(0.5, 0.5), float2(0.5, 0.5),
            float2(0.5, 0.5), float2(0.5, 0.5), float2(0.5, 0.5), float2(0.5, 0.5)
        };
        for (int index = 0; index < 8; index++) {
            int nextIndex = (index + 1) % 8;
            float span = centers[nextIndex] - centers[index];
            if (span <= 0.0) {
                span += 360.0;
            }
            float offset = hue - centers[index];
            if (offset < 0.0) {
                offset += 360.0;
            }
            if (offset <= span) {
                float2 transition = transitions[index];
                float weight = smoothstep(transition.x - transition.y, transition.x + transition.y, offset / span);
                return mix(shifts[index], shifts[nextIndex], weight);
            }
        }
        return float3(0.0);
    }

    static float3 fitGamut(float3 lab, float floorValue) {
        float limit = floorValue - 0.0001;
        float3 rgb = oklabToLinear(lab);
        if (minComponent(rgb) >= limit) {
            return rgb;
        }
        float low = 0.0;
        float high = 1.0;
        for (int step = 0; step < 8; step++) {
            float middle = 0.5 * (low + high);
            if (minComponent(oklabToLinear(float3(lab.x, lab.yz * middle))) >= limit) {
                low = middle;
            } else {
                high = middle;
            }
        }
        return oklabToLinear(float3(lab.x, lab.yz * low));
    }

    static float4 developPixel(float4 source, constant DevelopParameters &parameters) {
        float alpha = source.a;
        if (alpha <= 0.0) {
            return source;
        }

        float3 rgb = whiteBalance(source.rgb / alpha * exp2(parameters.tone.x), parameters.balance.z, parameters.balance.w);
        float floorValue = min(0.0, minComponent(rgb));

        float3 lab = linearToOklab(rgb);
        lab = withLightness(lab, toneLightness(lab.x, parameters.tone, parameters.balance));

        float chroma = length(lab.yz);
        float hue = chroma > 0.000001 ? atan2(lab.z, lab.y) * 57.2957795 : 0.0;
        if (hue < 0.0) {
            hue += 360.0;
        }
        float presence = smoothstep(0.0, 0.06, chroma);

        float3 band = bandShift(hue, parameters);
        float bandLightness = lab.x * exp2(0.7 * band.z * presence);
        chroma *= max(0.0, 1.0 + band.y) * min(bandLightness / max(lab.x, 0.0001), 1.0);
        lab.x = bandLightness;
        hue += 30.0 * band.x * presence;

        float vibrance = parameters.color.x;
        float skin = vibrance > 0.0 ? 1.0 - 0.6 * bump(hue, 55.0, 22.0) : 1.0;
        chroma *= max(0.0, 1.0 + vibrance * skin * (1.0 - smoothstep(0.0, 0.22, chroma)));
        chroma *= max(0.0, 1.0 + parameters.color.y);

        float angle = hue * 0.0174532925;
        lab.yz = chroma * float2(cos(angle), sin(angle));
        return float4(fitGamut(lab, floorValue) * alpha, alpha);
    }

    kernel void develop(
        texture2d<float, access::read> source [[texture(0)]],
        texture2d<float, access::write> destination [[texture(1)]],
        constant DevelopParameters &parameters [[buffer(0)]],
        uint2 position [[thread_position_in_grid]])
    {
        if (position.x >= destination.get_width() || position.y >= destination.get_height()) {
            return;
        }
        uint2 sourcePosition = uint2(int2(position) + parameters.inputOffset);
        destination.write(developPixel(source.read(sourcePosition), parameters), position);
    }
    """
}
