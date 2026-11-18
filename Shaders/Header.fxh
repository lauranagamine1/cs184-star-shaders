// Header.fxh: shared helpers for the team's effects
//
// Usage (from any .fx file in this folder):
//     #include "Header.fxh"
//
// Convention: functions take and return LINEAR color unless named otherwise.
// The ReShade back buffer is sRGB-encoded by default, so convert with
// SSO::SRGBToLinear() after sampling and SSO::LinearToSRGB() before output.

#ifndef HEADER_FXH
#define HEADER_FXH

#include "ReShade.fxh"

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

    // Blend back toward the original where the UI mask is 1
    float3 ApplyUIMask(float3 processed, float3 original, float mask)
    {
        return lerp(processed, original, mask);
    }
}

#endif // HEADER_FXH
