// Test.fx: debug views for checking Header.fxh in ReShade.
// Enable "Test" in the ReShade overlay and switch views in its settings.
//
// HOW TO USE THE HEADER IN A SHADER
// The header file is Shaders/Header.fxh.
// 1. Put your .fx file in the same Shaders/ folder.
// 2. Add this line at the top, after #include "ReShade.fxh":
//        #include "Header.fxh"
// 3. Call its functions with the SSO:: prefix, e.g. SSO::Luminance(color).

#include "ReShade.fxh"
#include "Header.fxh"

uniform int DebugView <
    ui_type = "combo";
    ui_label = "Debug view";
    ui_tooltip = "What each view should show:\n"
                 "Passthrough: the unchanged image\n"
                 "Luminance: a believable grayscale version\n"
                 "Depth: near = black, far = white (blank if depth isn't set up)\n"
                 "Round-trip error: almost pure black\n"
                 "UI mask: left half original, right half inverted";
    ui_items = "Passthrough\0"
               "Luminance\0"
               "Linearized depth\0"
               "sRGB round-trip error (x100)\0"
               "UI mask (left half masked)\0";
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
    {
        float depth = SSO::Depth(uv);
        return float3(depth, depth, depth);
    }
    if (DebugView == 3)
    {
        // Decode then re-encode; any visible color means the pair is not inverse.
        return abs(SSO::LinearToSRGB(lin) - original) * 100.0;
    }
    if (DebugView == 4)
    {
        float3 processed = SSO::LinearToSRGB(1.0 - lin);
        float mask = uv.x < 0.5 ? 1.0 : 0.0;
        return SSO::ApplyUIMask(processed, original, mask);
    }

    return original;
}

technique Test < ui_tooltip = "Sanity checks for Header.fxh"; >
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Test;
    }
}
