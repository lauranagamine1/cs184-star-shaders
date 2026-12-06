// SSAO + temporal history. Do not enable with SSAO.fx.

#include "SSAOCore.fxh"
#include "Temporal.fxh"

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

uniform float TemporalBlend <
    ui_category = "Temporal";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 0.95; ui_step = 0.01;
    ui_label = "History blend";
    ui_tooltip = "Set to 0 when paused.";
> = 0.65;

uniform float DepthReject <
    ui_category = "Temporal";
    ui_type = "slider";
    ui_min = 0.001; ui_max = 0.05; ui_step = 0.001;
    ui_label = "Depth reject";
> = 0.012;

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

texture TAO_RawTex    { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_BlurHTex  { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_BlurVTex  { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_HistTex   { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_PrevTex   { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_DepthTex  { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };
texture TAO_PrevDepth { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = R16F; };

sampler sRaw    { Texture = TAO_RawTex; };
sampler sBlurH  { Texture = TAO_BlurHTex; };
sampler sBlurV  { Texture = TAO_BlurVTex; };
sampler sHist   { Texture = TAO_HistTex; };
sampler sPrev   { Texture = TAO_PrevTex; };
sampler sDepth  { Texture = TAO_DepthTex; };
sampler sPrevDep{ Texture = TAO_PrevDepth; };

float PS_Occlusion(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return SSO::HorizonAO(uv, Radius, Intensity, Bias, Power);
}

float PS_Depth(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return SSO::Depth(uv);
}

float PS_Temporal(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float curr = tex2D(sBlurV, uv).r;
    float depth = tex2D(sDepth, uv).r;
    float hist = tex2D(sPrev, uv).r;
    float histDepth = tex2D(sPrevDep, uv).r;
    float w = SSO::TemporalWeight(depth, histDepth, DepthReject);
    // An empty history buffer is 0, which is "fully occluded", not "no data".
    w *= step(1e-4, histDepth);
    return SSO::BlendHistory(curr, hist, w, TemporalBlend);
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

float PS_StoreHist(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return tex2D(sHist, uv).r;
}

float PS_StoreDepth(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return tex2D(sDepth, uv).r;
}

float3 PS_Composite(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return SSO::CompositeAO(tex2D(ReShade::BackBuffer, uv).rgb, SSO::SampleAO(sHist, uv, DepthThreshold));
}

technique TemporalAO <
    ui_tooltip = "SSAO + temporal filter. Use instead of SSAO, not with it.";
>
{
    pass Occlusion  { VertexShader = PostProcessVS; PixelShader = PS_Occlusion;  RenderTarget = TAO_RawTex; }
    pass Depth      { VertexShader = PostProcessVS; PixelShader = PS_Depth;      RenderTarget = TAO_DepthTex; }
    pass BlurH      { VertexShader = PostProcessVS; PixelShader = PS_BlurH;      RenderTarget = TAO_BlurHTex; }
    pass BlurV      { VertexShader = PostProcessVS; PixelShader = PS_BlurV;      RenderTarget = TAO_BlurVTex; }
    pass Temporal   { VertexShader = PostProcessVS; PixelShader = PS_Temporal;   RenderTarget = TAO_HistTex; }
    pass StoreHist  { VertexShader = PostProcessVS; PixelShader = PS_StoreHist; RenderTarget = TAO_PrevTex; }
    pass StoreDepth { VertexShader = PostProcessVS; PixelShader = PS_StoreDepth; RenderTarget = TAO_PrevDepth; }
    pass Composite  { VertexShader = PostProcessVS; PixelShader = PS_Composite; }
}