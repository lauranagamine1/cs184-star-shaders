// Debug views for Header.fxh — enable Test in ReShade and pick a view from settings.

#include "ReShade.fxh"
#include "Header.fxh"

uniform int DebugView <
    ui_type = "combo";
    ui_label = "Debug view";
    ui_tooltip = "Passthrough, luma, depth, round-trip error,\n"
                 "UI mask (left half original, right half inverted),\n"
                 "view normal, view Z scale, eye depth.";
    ui_items = "Passthrough\0"
               "Luminance\0"
               "Linearized depth\0"
               "sRGB round-trip error (x100)\0"
               "UI mask (left half masked)\0"
               "View normal (RGB)\0"
               "View position (scaled Z)\0"
               "Eye depth\0";
> = 0;

float3 PS_Test(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    float3 lin = SSO::SRGBToLinear(original);

    if (DebugView == 1)
    {
        float luma = SSO::Luminance(lin);
        return SSO::LinearToSRGB(float3(luma, luma, luma));
    }
    if (DebugView == 2)
        return float3(SSO::Depth(uv).xxx);
    if (DebugView == 3)
        return abs(SSO::LinearToSRGB(lin) - original) * 100.0;
    if (DebugView == 4)
    {
        float3 processed = SSO::LinearToSRGB(1.0 - lin);
        float mask = uv.x < 0.5 ? 1.0 : 0.0;
        return SSO::ApplyUIMask(processed, original, mask);
    }
    if (DebugView == 5)
        return SSO::ViewNormal(uv) * 0.5 + 0.5;
    if (DebugView == 6)
    {
        float t = saturate(SSO::ViewPosition(uv).z / RESHADE_DEPTH_LINEARIZATION_FAR_PLANE);
        return float3(t, t, t);
    }
    if (DebugView == 7)
    {
        float t = saturate(SSO::EyeDepth(SSO::Depth(uv)) / RESHADE_DEPTH_LINEARIZATION_FAR_PLANE);
        return float3(t, t, t);
    }

    return original;
}

technique Test < ui_tooltip = "Header sanity checks (depth, normals, color space)."; >
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Test;
    }
}