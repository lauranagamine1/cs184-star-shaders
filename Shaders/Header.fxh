// Shared color/depth/geometry helpers. Include from any .fx in this folder.
// Colors are linear unless noted; convert back buffer with SRGBToLinear / LinearToSRGB.

#ifndef HEADER_FXH
#define HEADER_FXH

#include "ReShade.fxh"

uniform float2 FOV < source = "fov"; >; // horizontal / vertical, radians

#ifndef RESHADE_DEPTH_LINEARIZATION_NEAR_PLANE
    #define RESHADE_DEPTH_LINEARIZATION_NEAR_PLANE 0.1
#endif
#ifndef RESHADE_DEPTH_LINEARIZATION_FAR_PLANE
    #define RESHADE_DEPTH_LINEARIZATION_FAR_PLANE 1000.0
#endif
#ifndef RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN
    #define RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN 0
#endif

#ifndef SKY_DEPTH
    #define SKY_DEPTH 0.999
#endif

namespace SSO
{
    // Gamma-2.2 approximation of the sRGB transfer curve (cheap, close enough
    // for most effects). abs() keeps pow() defined for negative inputs.
    float3 SRGBToLinear(float3 c) { return pow(abs(c), 2.2); }
    float3 LinearToSRGB(float3 c) { return pow(abs(c), 1.0 / 2.2); }

    // Rec. 709 / sRGB luma weights. Input must be linear.
    float Luminance(float3 linearRGB)
    {
        return dot(linearRGB, float3(0.2126, 0.7152, 0.0722));
    }

    // 0 = near, 1 = far. Needs depth access set up for the game
    // (check with ReShade's DisplayDepth.fx).
    float Depth(float2 uv) { return ReShade::GetLinearizedDepth(uv); }

    // Perspective depth in [0, 1] (0 near, 1 far) to view-space Z.
    // Matches ReShade's depth buffer with the logarithmic option left off.
    float EyeDepth(float linearDepth)
    {
        float nearPlane = RESHADE_DEPTH_LINEARIZATION_NEAR_PLANE;
        float farPlane = RESHADE_DEPTH_LINEARIZATION_FAR_PLANE;
        return (nearPlane * farPlane)
             / (farPlane - linearDepth * (farPlane - nearPlane));
    }

    // View-space position from UV and linearized depth. Uses vertical FOV from ReShade.
    // Sky pixels (depth >= SKY_DEPTH) return a large forward position so normals/AO can skip them.
    float3 ViewPosition(float2 uv)
    {
        float d = Depth(uv);
        if (d >= SKY_DEPTH)
            return float3(0.0, 0.0, 1.0e7);

        float z = EyeDepth(d);
        float2 ndc = uv * 2.0 - 1.0;
        ndc.y = -ndc.y;
#if RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN
        ndc.y = -ndc.y;
#endif
        float tanHalfFovX = tan(FOV.x * 0.5);
        float tanHalfFovY = tan(FOV.y * 0.5);
        return float3(ndc.x * z * tanHalfFovX, ndc.y * z * tanHalfFovY, z);
    }

    // Finite differences on ViewPosition. A neighbor across the tree edge is
    // skipped, and the kept side is still pointed along +screen so the
    // normal does not flip. Otherwise the grass around a trunk tilts toward
    // the tree and the occlusion wraps all the way around it.
    float3 ViewNormal(float2 uv)
    {
        float2 px = BUFFER_PIXEL_SIZE;
        float d = Depth(uv);
        float3 p = ViewPosition(uv);
        float2 xDir = float2(px.x, 0.0);
        float2 yDir = float2(0.0, px.y);

        float3 tx = abs(Depth(uv + xDir) - d) <= abs(Depth(uv - xDir) - d)
            ? ViewPosition(uv + xDir) - p
            : p - ViewPosition(uv - xDir);
        float3 ty = abs(Depth(uv + yDir) - d) <= abs(Depth(uv - yDir) - d)
            ? ViewPosition(uv + yDir) - p
            : p - ViewPosition(uv - yDir);

        float3 n = cross(tx, ty);
        float len = dot(n, n);
        // +Z is into the scene, so the fallback faces back toward the camera.
        return len > 1e-12 ? normalize(n) : float3(0.0, 0.0, -1.0);
    }

    // Inverse of ViewPosition (valid when p.z > 0).
    float2 ViewUVFromPosition(float3 p)
    {
        float2 ndc = float2(p.x / (p.z * tan(FOV.x * 0.5)), -p.y / (p.z * tan(FOV.y * 0.5)));
        return ndc * 0.5 + 0.5;
    }

    // Jimenez interleaved gradient noise (stable per pixel, varies with frame).
    float InterleavedGradientNoise(float2 uv, float frame)
    {
        float3 magic = float3(0.06711056, 0.00583715, 52.9829189);
        return frac(magic.z * frac(dot(uv + frame * magic.xy, magic.xy)));
    }

    // Hash noise in [0,1] for grain / jitter.
    float Hash11(float p)
    {
        p = frac(p * 0.1031);
        p *= p + 33.33;
        p *= p + p;
        return frac(p);
    }

    float Hash12(float2 p)
    {
        float3 p3 = frac(float3(p.xyx) * 0.1031);
        p3 += dot(p3, p3.yzx + 33.33);
        return frac((p3.x + p3.y) * p3.z);
    }

    // Blend back toward the original where the UI mask is 1
    float3 ApplyUIMask(float3 processed, float3 original, float mask)
    {
        return lerp(processed, original, mask);
    }
}

#endif // HEADER_FXH