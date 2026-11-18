// IncludeTest.fx: does nothing to the image.
// It only checks that Header.fxh can be included and called.
// If this compiles in ReShade, the header works.

#include "ReShade.fxh"
#include "Header.fxh"

float3 PS_IncludeTest(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 color = tex2D(ReShade::BackBuffer, uv).rgb;

    // Calls a header function; mask = 1 returns the original color unchanged.
    return SSO::ApplyUIMask(color, color, 1.0);
}

technique IncludeTest
{
    pass
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_IncludeTest;
    }
}
