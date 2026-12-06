// Shared horizon AO + bilateral weights for SSAO.fx and TemporalAO.fx.

#ifndef SSAO_CORE_FXH
#define SSAO_CORE_FXH

#include "ReShade.fxh"
#include "Header.fxh"

#ifndef SSAO_DIRS
    #define SSAO_DIRS 4
#endif
#ifndef SSAO_STEPS
    #define SSAO_STEPS 4
#endif

// Keep unroll counts modest so fxc/d3dcompiler can unroll (preset can lower, not raise past these).
#if SSAO_DIRS > 6
    #undef SSAO_DIRS
    #define SSAO_DIRS 6
#endif
#if SSAO_STEPS > 8
    #undef SSAO_STEPS
    #define SSAO_STEPS 8
#endif

namespace SSO
{
    // Pixel radius from linearized depth (0 near, 1 far). Capped so a mid-field
    // tree cannot grow a screen-wide ring when view-space Z is compressed.
    float AORadiusPixels(float linearDepth, float radiusView)
    {
        float pixels = radiusView * 4.0 / max(linearDepth, 0.1);
        return clamp(pixels, 2.0, 12.0);
    }

    // 1 = fully lit, 0 = fully occluded.
    // Each direction keeps the highest sample above the surface (the horizon).
    // Averaging every step would hide a tall occluder behind the empty air
    // in front of it. Flat ground stays near 1 because those samples lie on
    // the plane. Sky samples are not occluders.
    float HorizonAO(float2 uv, float radiusView, float intensity, float bias, float power)
    {
        float depth = Depth(uv);
        if (depth >= SKY_DEPTH)
            return 1.0;

        float3 P = ViewPosition(uv);
        float3 N = ViewNormal(uv);
        float radiusPx = AORadiusPixels(depth, radiusView);
        float occlusion = 0.0;

        [unroll]
        for (int d = 0; d < SSAO_DIRS; d++)
        {
            float angle = (float(d) + 0.25) * 6.2831853 / (float)SSAO_DIRS;
            float2 dir = float2(cos(angle), sin(angle));
            float horizon = 0.0;

            [unroll]
            for (int s = 0; s < SSAO_STEPS; s++)
            {
                // t = 0 at the pixel, t = 1 at the edge of the search radius.
                float t = ((float)s + 0.5) / (float)SSAO_STEPS;
                float2 sampleUV = saturate(uv + dir * BUFFER_PIXEL_SIZE * (t * radiusPx));
                float sd = Depth(sampleUV);
                float sky = step(SKY_DEPTH - 1e-5, sd);

                float3 V = ViewPosition(sampleUV) - P;
                float dist = length(V);
                V /= max(dist, 1e-4);

                // Canopy vs grass is a large depth gap, not a contact.
                float rel = abs(EyeDepth(sd) - P.z) / max(P.z, 1e-3);
                float contact = 1.0 - smoothstep(0.08, 0.28, rel);
                // sin(horizon) above the surface, times 1 - (d/R)^2.
                // A trunk at the outer sample must not count as much as
                // grass touching the pixel, or the darkening becomes a
                // disk shifted toward the camera.
                float falloff = saturate(1.0 - t * t);
                float elevation = saturate(dot(N, V)) * contact * (1.0 - sky) * falloff;
                horizon = max(horizon, elevation);
            }

            occlusion += saturate(horizon - bias);
        }

        occlusion /= (float)SSAO_DIRS;
        // Power > 1 softens the darkening instead of crushing midtones.
        occlusion = pow(saturate(occlusion), max(power, 0.5));
        return saturate(1.0 - occlusion * intensity);
    }

    // AO is ambient only. Near-white pixels (sun, stars) are emissive on an LDR buffer.
    float3 CompositeAO(float3 encoded, float ao)
    {
        float3 scene = SRGBToLinear(encoded);
        float luma = Luminance(scene);
        float emissive = smoothstep(0.75, 0.98, luma);
        ao = lerp(saturate(ao), 1.0, emissive);
        return LinearToSRGB(scene * ao);
    }

    float AOBilateralWeight(float centerDepth, float sampleDepth, float threshold)
    {
        float dz = abs(centerDepth - sampleDepth);
        float sigma = max(threshold * threshold, 1e-8);
        return exp(-dz * dz / sigma);
    }

    // Half-res AO sampled at full res. Bilinear filtering alone smears the
    // tree's occlusion onto the grass and the sky around the whole silhouette.
    float SampleAO(sampler sAO, float2 uv, float threshold)
    {
        float2 texel = BUFFER_PIXEL_SIZE * 2.0;
        float centerDepth = Depth(uv);
        float2 base = uv - texel * 0.5;
        float sum = 0.0;
        float wSum = 0.0;

        [unroll]
        for (int y = 0; y < 2; y++)
        {
            [unroll]
            for (int x = 0; x < 2; x++)
            {
                float2 u = base + texel * float2(x, y);
                float w = AOBilateralWeight(centerDepth, Depth(u), threshold);
                sum += tex2D(sAO, u).r * w;
                wSum += w;
            }
        }
        return sum / max(wSum, 1e-5);
    }

    // 5-tap separable bilateral blur weight sum (fixed unroll for ReShade).
    float BilateralBlur5(sampler sTex, float2 uv, float2 offset, float centerDepth, float threshold)
    {
        float sum = 0.0;
        float wSum = 0.0;

        [unroll]
        for (int i = 0; i < 5; i++)
        {
            int o = i - 2;
            float2 u = uv + offset * (float)o;
            float w = AOBilateralWeight(centerDepth, Depth(u), threshold);
            sum += tex2D(sTex, u).r * w;
            wSum += w;
        }
        return sum / max(wSum, 1e-5);
    }
}

#endif