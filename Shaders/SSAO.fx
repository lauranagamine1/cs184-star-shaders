#include "ReShade.fxh"
#include "SSAOCore.fxh"

uniform float Radius <
    ui_category = "Occlusion";
    ui_type = "slider";
    ui_min = 0.5; ui_max = 8.0; ui_step = 0.05;
    ui_label = "Radius";
> = 2.0;

uniform float Intensity <
    ui_category = "Occlusion";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 3.0; ui_step = 0.01;
    ui_label = "Intensity";
> = 1.0;

uniform float Bias <
    ui_category = "Occlusion";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 0.5; ui_step = 0.001;
    ui_label = "Angle bias";
> = 0.08;

uniform float Power <
    ui_category = "Occlusion";
    ui_type = "slider";
    ui_min = 0.5; ui_max = 4.0; ui_step = 0.05;
    ui_label = "Contrast";
> = 1.8;

uniform float BlurStrength <
    ui_category = "Blur";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 4.0; ui_step = 0.05;
    ui_label = "Blur (px)";
> = 2.0;

uniform float DepthThreshold <
    ui_category = "Blur";
    ui_type = "slider";
    ui_min = 0.001; ui_max = 0.05; ui_step = 0.001;
    ui_label = "Edge sharpness";
> = 0.01;

texture SSAO_RawTex   { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture SSAO_BlurHTex { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture SSAO_BlurVTex { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };

sampler sRaw   { Texture = SSAO_RawTex; };
sampler sBlurH { Texture = SSAO_BlurHTex; };
sampler sBlurV { Texture = SSAO_BlurVTex; };

float PS_Occlusion(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return SSO::HorizonAO(uv, Radius, Intensity, Bias, Power);
}

float PS_BlurH(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (BlurStrength <= 0.0)
        return tex2D(sRaw, uv).r;
    return SSO::BilateralBlur5(sRaw, uv, float2(BUFFER_PIXEL_SIZE.x * BlurStrength, 0.0), SSO::Depth(uv), DepthThreshold);
}

float PS_BlurV(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (BlurStrength <= 0.0)
        return tex2D(sBlurH, uv).r;
    return SSO::BilateralBlur5(sBlurH, uv, float2(0.0, BUFFER_PIXEL_SIZE.y * BlurStrength), SSO::Depth(uv), DepthThreshold);
}

float3 PS_Composite(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return SSO::CompositeAO(tex2D(ReShade::BackBuffer, uv).rgb, SSO::SampleAO(sBlurV, uv, DepthThreshold));
}

technique SSAO <
    ui_tooltip = "Half-res horizon AO with depth-aware blur. Needs depth + Test normal view.";
>
{
    pass Occlusion { VertexShader = PostProcessVS; PixelShader = PS_Occlusion; RenderTarget = SSAO_RawTex; }
    pass BlurH     { VertexShader = PostProcessVS; PixelShader = PS_BlurH;     RenderTarget = SSAO_BlurHTex; }
    pass BlurV     { VertexShader = PostProcessVS; PixelShader = PS_BlurV;     RenderTarget = SSAO_BlurVTex; }
    pass Composite { VertexShader = PostProcessVS; PixelShader = PS_Composite; }
}