#include "ReShade.fxh"
#include "Header.fxh"

// Height fog: analytic integral of exponential density along the view ray
// (Quilez). Distance is linearized depth, so the sliders stay in "fraction
// of the far plane" instead of raw view units.
// Shafts march toward one large bright region, the same test bloom uses:
// downsample until only a big light still has energy, then keep the one
// that stands out from the area around it. The march is dithered and blurred
// so the samples read as one shaft. Trees block it where the depth is near.

#ifndef SHAFT_SAMPLES
    #define SHAFT_SAMPLES 16
#endif

#if SHAFT_SAMPLES > 24
    #undef SHAFT_SAMPLES
    #define SHAFT_SAMPLES 24
#endif

uniform float3 FogColor <
    ui_category = "Fog";
    ui_type = "color";
    ui_label = "Color";
> = float3(0.62, 0.78, 0.72);

uniform float FogAmount <
    ui_category = "Fog";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 4.0; ui_step = 0.01;
    ui_label = "Density";
    ui_tooltip = "Light haze. Near grass stays clear, the horizon and the sky pick up a little color. If this slider still shows an old value, set it to 0.06.";
> = 0.06;

uniform float FogFalloff <
    ui_category = "Fog";
    ui_type = "slider";
    ui_min = 0.2; ui_max = 6.0; ui_step = 0.05;
    ui_label = "Height falloff";
    ui_tooltip = "How fast fog thins as it rises above the ground. Higher hugs the meadow.";
> = 1.25;

uniform float FogBase <
    ui_category = "Fog";
    ui_type = "slider";
    ui_min = -1.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Base height";
    ui_tooltip = "0 sits the fog on the camera's horizontal. Positive lifts a thicker layer.";
> = 0.0;

uniform float SunPlacement <
    ui_category = "Light";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Placed sun";
    ui_tooltip = "0 uses the large sky light (sun or moon). 1 uses Sun on screen instead.";
> = 0.0;

uniform float2 SunScreenPos <
    ui_category = "Light";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
    ui_label = "Sun on screen";
    ui_tooltip = "Only used when Placed sun is above 0. Drag onto the bright sun.";
> = float2(0.72, 0.18);

uniform float ShaftScale <
    ui_category = "Light";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
    ui_label = "Shaft strength";
    ui_tooltip = "How much of the sun pixel is scattered into the fog. 0 skips the shaft march. Also off when Density is 0.";
> = 0.5;

uniform float ShaftDecay <
    ui_category = "Light";
    ui_type = "slider";
    ui_min = 0.85; ui_max = 0.99; ui_step = 0.001;
    ui_label = "Shaft decay";
> = 0.96;

// Optical depth along the view ray, not yet scaled by Density.
// Distance is 0 at the camera and 1 at the far plane. The sky goes a little
// past that, not several times farther, or the whole sky becomes fog.
// Height falls off along the view direction: the horizon hazes, overhead stays clearer.
float FogPath(float2 uv, float depth)
{
    float k = max(FogFalloff, 0.05);
    float rho = exp(k * FogBase);

    float2 ndc = uv * 2.0 - 1.0;
    ndc.y = -ndc.y;
#if RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN
    ndc.y = -ndc.y;
#endif
    float3 rd = normalize(float3(ndc.x * tan(FOV.x * 0.5), ndc.y * tan(FOV.y * 0.5), 1.0));

    float sky = step(SKY_DEPTH, depth);
    float t = lerp(depth, 1.15, sky);
    float x = k * rd.y * t;
    // (1 - exp(-k*mu*t)) / (k*mu). At the horizon mu is 0 and this
    // reduces to rho * t, so the integral stays finite.
    float series = abs(x) < 1e-3 ? 1.0 : (1.0 - exp(-x)) / x;
    float integ = rho * series * t;

    float grain = lerp(0.97, 1.03, SSO::Hash12(uv * float2(70.0, 40.0)));
    return min(max(integ, 0.0), 4.0) * grain;
}

float LumaAt(float2 uv)
{
    return SSO::Luminance(SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, uv).rgb));
}

float SkyAt(float2 uv)
{
    return step(SKY_DEPTH - 1e-4, SSO::Depth(uv));
}

float Down4(sampler s, float2 uv, float2 texel)
{
    float acc = tex2D(s, uv + texel * float2(-1.0, -1.0)).r;
    acc += tex2D(s, uv + texel * float2( 1.0, -1.0)).r;
    acc += tex2D(s, uv + texel * float2(-1.0,  1.0)).r;
    acc += tex2D(s, uv + texel * float2( 1.0,  1.0)).r;
    return acc * 0.25;
}

// Quarter-res luma, then two more averages. A star is gone by the last one.
// A sun or moon still fills it.
texture FogLum0 { Width = BUFFER_WIDTH >> 2; Height = BUFFER_HEIGHT >> 2; Format = R16F; };
texture FogLum1 { Width = BUFFER_WIDTH >> 3; Height = BUFFER_HEIGHT >> 3; Format = R16F; };
texture FogLum2 { Width = BUFFER_WIDTH >> 4; Height = BUFFER_HEIGHT >> 4; Format = R16F; };
texture FogSunGrid { Width = 8; Height = 8; Format = RGBA16F; };
texture FogSunTex  { Width = 1; Height = 1; Format = RGBA16F; };
texture FogShaft   { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };
texture FogShaftH  { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };

sampler sFogLum0 { Texture = FogLum0; MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
sampler sFogLum1 { Texture = FogLum1; MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
sampler sFogLum2 { Texture = FogLum2; MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
sampler sFogSunGrid { Texture = FogSunGrid; MinFilter = POINT; MagFilter = POINT; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
sampler sFogSun { Texture = FogSunTex; MinFilter = POINT; MagFilter = POINT; MipFilter = POINT; };
sampler sFogShaft { Texture = FogShaft; MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };
sampler sFogShaftH { Texture = FogShaftH; MinFilter = LINEAR; MagFilter = LINEAR; MipFilter = POINT; AddressU = CLAMP; AddressV = CLAMP; };

float PS_Lum0(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 o = BUFFER_PIXEL_SIZE;
    return 0.25 * (LumaAt(uv + float2(-o.x, -o.y)) + LumaAt(uv + float2(o.x, -o.y))
                 + LumaAt(uv + float2(-o.x,  o.y)) + LumaAt(uv + float2(o.x,  o.y)));
}

float PS_Lum1(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return Down4(sFogLum0, uv, float2(4.0 / BUFFER_WIDTH, 4.0 / BUFFER_HEIGHT));
}

float PS_Lum2(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return Down4(sFogLum1, uv, float2(8.0 / BUFFER_WIDTH, 8.0 / BUFFER_HEIGHT));
}

float4 TakeMax(float4 best, float4 s)
{
    return lerp(best, s, step(best.x, s.x));
}

// x = how much this region stands out, yz = uv, w = its brightness.
// Standing out is what gets picked. Brightness is what scales the shaft.
float4 PS_FindLight(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 id = floor(uv * 8.0);
    float2 origin = id / 8.0;
    float2 size = 1.0 / 8.0;
    float2 texel = float2(16.0 / BUFFER_WIDTH, 16.0 / BUFFER_HEIGHT);
    float4 best = float4(0.0, origin + size * 0.5, 0.0);

    [unroll]
    for (int y = 0; y < 8; y++)
    {
        [unroll]
        for (int x = 0; x < 8; x++)
        {
            float2 p = origin + size * ((float2(x, y) + 0.5) / 8.0);
            float lum = tex2D(sFogLum2, p).r;
            float far = Down4(sFogLum2, p, texel * 3.0);
            float sky = SkyAt(saturate(p + texel));
            sky += SkyAt(saturate(p - texel));
            sky += SkyAt(saturate(p + float2(texel.x, -texel.y)));
            sky += SkyAt(saturate(p + float2(-texel.x, texel.y)));
            sky *= 0.25;
            // Brighter than the surrounding coarse cells, and either in the
            // sky or bright enough that a sun sprite with no sky depth still counts.
            float score = lum * saturate(lum - far) * max(sky, step(0.55, lum));
            best = TakeMax(best, float4(score, p.x, p.y, lum));
        }
    }

    return best;
}

float4 PS_PickLight(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 best = 0.0;

    [unroll]
    for (int y = 0; y < 8; y++)
    {
        [unroll]
        for (int x = 0; x < 8; x++)
            best = TakeMax(best, tex2D(sFogSunGrid, (float2(x, y) + 0.5) / 8.0));
    }

    return best;
}

float3 LightShafts(float2 uv, float2 sunUV, float sourceAmt, float jitter)
{
    float2 px = BUFFER_PIXEL_SIZE * 8.0;
    float3 source = SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, saturate(sunUV)).rgb);
    source += SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, saturate(sunUV + float2(px.x, 0.0))).rgb);
    source += SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, saturate(sunUV - float2(px.x, 0.0))).rgb);
    source += SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, saturate(sunUV + float2(0.0, px.y))).rgb);
    source += SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, saturate(sunUV - float2(0.0, px.y))).rgb);
    source *= 0.2;

    float2 delta = (uv - sunUV) / (float)SHAFT_SAMPLES;
    float2 pos = uv - delta * jitter;
    float clear = 0.0;
    float decay = 1.0;
    float weight = 0.0;

    [unroll]
    for (int i = 0; i < SHAFT_SAMPLES; i++)
    {
        pos -= delta;
        float inside = step(0.0, pos.x) * step(pos.x, 1.0) * step(0.0, pos.y) * step(pos.y, 1.0);
        float open = smoothstep(0.35, 0.92, SSO::Depth(saturate(pos)));
        clear += open * decay * inside;
        weight += decay;
        decay *= ShaftDecay;
    }

    float2 aspect = float2(BUFFER_ASPECT_RATIO, 1.0);
    float dist = length((uv - sunUV) * aspect);
    float fade = exp(-dist * 1.25);
    return source * sourceAmt * fade * (clear / max(weight, 1e-4));
}

float4 PS_Shafts(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (ShaftScale <= 0.0 || FogAmount <= 0.0)
        return float4(0.0, 0.0, 0.0, 0.0);

    float4 found = tex2D(sFogSun, float2(0.5, 0.5));
    float2 sunUV = found.yz;
    float lum = found.w;
    if (SunPlacement > 0.0)
    {
        sunUV = lerp(found.yz, saturate(SunScreenPos), SunPlacement);
        lum = lerp(found.w, tex2D(sFogLum2, sunUV).r, SunPlacement);
    }

    float sourceAmt = smoothstep(0.08, 0.45, lum) * lerp(0.5, 1.0, saturate(lum));
    float jitter = SSO::InterleavedGradientNoise(pos.xy, 0.0);
    return float4(LightShafts(uv, sunUV, sourceAmt, jitter), 1.0);
}

float3 Blur5(sampler s, float2 uv, float2 dir)
{
    float3 c = tex2D(s, uv).rgb * 0.227027;
    c += tex2D(s, uv + dir * 1.384615).rgb * 0.316216;
    c += tex2D(s, uv - dir * 1.384615).rgb * 0.316216;
    c += tex2D(s, uv + dir * 3.230769).rgb * 0.070270;
    c += tex2D(s, uv - dir * 3.230769).rgb * 0.070270;
    return c;
}

float4 PS_BlurH(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 dir = float2(2.0 / BUFFER_WIDTH, 0.0);
    return float4(Blur5(sFogShaft, uv, dir), 1.0);
}

float3 PS_Volumetrics(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 original = tex2D(ReShade::BackBuffer, uv).rgb;
    // No medium, no scattering. Shafts are light in the fog, not a separate veil.
    if (FogAmount <= 0.0)
        return original;

    float depth = SSO::Depth(uv);
    float3 scene = SSO::SRGBToLinear(original);
    float3 scatter = SSO::SRGBToLinear(FogColor);
    float path = FogPath(uv, depth);
    float optical = FogAmount * path;

    float fogT = saturate(1.0 - exp(-optical));
    scene = lerp(scene, scatter, fogT);
    if (ShaftScale > 0.0)
    {
        float2 dir = float2(0.0, 2.0 / BUFFER_HEIGHT);
        scene += Blur5(sFogShaftH, uv, dir) * ShaftScale * max(fogT, 0.35);
    }

    return SSO::LinearToSRGB(saturate(scene));
}

technique VolumetricFog <
    ui_tooltip = "Height fog. Shafts come from the large bright region that stands out from its surroundings, the same kind of light bloom keeps. A brighter one contributes more.";
>
{
    pass Lum0 { VertexShader = PostProcessVS; PixelShader = PS_Lum0; RenderTarget = FogLum0; }
    pass Lum1 { VertexShader = PostProcessVS; PixelShader = PS_Lum1; RenderTarget = FogLum1; }
    pass Lum2 { VertexShader = PostProcessVS; PixelShader = PS_Lum2; RenderTarget = FogLum2; }
    pass FindLight
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_FindLight;
        RenderTarget = FogSunGrid;
    }
    pass PickLight
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_PickLight;
        RenderTarget = FogSunTex;
    }
    pass Shafts
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Shafts;
        RenderTarget = FogShaft;
    }
    pass BlurH
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_BlurH;
        RenderTarget = FogShaftH;
    }
    pass Apply
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Volumetrics;
    }
}
