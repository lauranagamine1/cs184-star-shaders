#include "ReShade.fxh"
#include "Header.fxh"

uniform int framecount < source = "framecount"; >;

uniform float Amount <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 0.5; ui_step = 0.005;
    ui_label = "Amount";
> = 0.08;

uniform float Size <
    ui_type = "slider";
    ui_min = 0.5; ui_max = 4.0; ui_step = 0.05;
    ui_label = "Size (px)";
> = 1.5;

uniform float LumaResponse <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Midtone bias";
> = 0.6;

float3 PS_FilmGrain(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    float3 scene = SSO::SRGBToLinear(original);
    float luma = SSO::Luminance(scene);

    // One grain cell per Size pixels, swapped once per frame. Frame time
    // would make the pattern swim whenever the frame rate changes.
    float2 cell = floor(uv * BUFFER_SCREEN_SIZE / max(Size, 0.5));
    float n = SSO::InterleavedGradientNoise(cell, (float)framecount);
    float n2 = SSO::Hash12(cell + float2(19.1, 47.7) * ((float)framecount + 1.0));
    n = (n + n2) - 1.0;

    // Linear 0.5 is a bright gray on screen. The displayed midtone is what
    // should carry the grain, and film grain scales the exposure.
    float display = pow(saturate(luma), 1.0 / 2.2);
    float mid = 1.0 - abs(display - 0.5) * 2.0;
    float weight = lerp(1.0, mid, LumaResponse);
    scene *= 1.0 + n * Amount * weight;

    return SSO::LinearToSRGB(saturate(scene));
}

technique FilmGrain <
    ui_tooltip = "Animated grain in linear space. Put before AntiAliasing.";
>
{
    pass Apply
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_FilmGrain;
    }
}