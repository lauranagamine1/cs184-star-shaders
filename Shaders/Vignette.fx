#include "ReShade.fxh"
#include "Header.fxh"

uniform float Strength <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Strength";
> = 0.45;

uniform float2 Center <
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
    ui_label = "Center";
> = float2(0.5, 0.5);

uniform float Roundness <
    ui_type = "slider";
    ui_min = 0.5; ui_max = 3.0; ui_step = 0.05;
    ui_label = "Roundness";
> = 1.0;

uniform float Softness <
    ui_type = "slider";
    ui_min = 0.05; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Softness";
> = 0.55;

float VignetteMask(float2 uv)
{
    float2 d = abs(uv - Center);
    float aspect = BUFFER_WIDTH * BUFFER_RCP_HEIGHT;
    d.x *= aspect / Roundness;
    d.y *= Roundness;
    float r = length(d);
    return 1.0 - smoothstep(1.0 - Softness, 1.0, r * 1.414);
}

float3 PS_Vignette(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    float3 scene = SSO::SRGBToLinear(original);
    float mask = lerp(1.0, VignetteMask(uv), Strength);
    return SSO::LinearToSRGB(scene * mask);
}

technique Vignette <
    ui_tooltip = "Darkens corners; no depth needed.";
>
{
    pass Apply
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Vignette;
    }
}