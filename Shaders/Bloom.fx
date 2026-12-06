// Bloom.fx: local-contrast bloom from a downsample/upsample mip pyramid.

#include "ReShade.fxh"
#include "Header.fxh"

// Soft-knee width as a fraction of Threshold. 0 = hard cutoff.
#ifndef BLOOM_KNEE
    #define BLOOM_KNEE 0.5
#endif

// Mip level used as the local average (about 8 px at 1, 32 px at 3, 64 px at 4, 128 px at 5).
// Should be larger than the lights you want to glow.
#ifndef BLOOM_LOCAL_LEVEL
    #define BLOOM_LOCAL_LEVEL 4
#endif

// Reducing each 2x2 block: 0 = average, 1 = brightest pixel. Higher keeps single-pixel stars bright.
#ifndef BLOOM_POINT_LIGHT
    #define BLOOM_POINT_LIGHT 0.75
#endif

// Starburst taps per half-ray. Max ray length is 8 px per tap. More taps = longer rays, slower.
#ifndef STARBURST_TAPS
    #define STARBURST_TAPS 24
#endif

// Depth at or beyond this counts as sky.
#ifndef SKY_DEPTH
    #define SKY_DEPTH 0.999
#endif

uniform float Threshold <
    ui_category = "Extract";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.5; ui_step = 0.01;
    ui_label = "Threshold";
    ui_tooltip = "Linear brightness above which pixels start to glow (after local contrast).";
> = 0.3;

uniform float LocalContrast <
    ui_category = "Extract";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Local contrast";
    ui_tooltip = "High: small bright sources (sun, stars) glow, large bright areas (sky, clouds) mostly do not.\n"
                 "0 = plain brightness threshold.";
> = 0.7;

uniform float GlowRadius <
    ui_category = "Glow";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 3.0; ui_step = 0.01;
    ui_label = "Radius";
    ui_tooltip = "0 = tight glow only, 1 = all levels equal, above 1 = widest levels dominate.";
> = 1.0;

uniform float LargeLightGlow <
    ui_category = "Glow";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 2.0; ui_step = 0.01;
    ui_label = "Large light glow";
    ui_tooltip = "Wider, stronger glow for big light sources (sun) without changing small ones (stars).";
> = 0.5;

uniform float Intensity <
    ui_category = "Glow";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 4.0; ui_step = 0.01;
    ui_label = "Intensity";
> = 0.5;

uniform float Starburst <
    ui_category = "Glow";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 8.0; ui_step = 0.05;
    ui_label = "Starburst";
    ui_tooltip = "Strength of 8-ray streaks from bright spots. 0 = off.";
> = 0.0;

uniform float StarburstLength <
    ui_category = "Glow";
    ui_type = "slider";
    ui_min = 16.0; ui_max = STARBURST_TAPS * 8.0; ui_step = 1.0;
    ui_label = "Starburst length (px)";
    ui_tooltip = "Ray length in screen pixels. Raise STARBURST_TAPS for a higher maximum.";
> = 144.0;

uniform float3 BloomTint <
    ui_category = "Color";
    ui_type = "color";
    ui_label = "Bloom tint";
    ui_tooltip = "Multiplied into the glow only. White = no change.";
> = float3(1.0, 1.0, 1.0);

uniform float SkyLightBoost <
    ui_category = "Depth";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 8.0; ui_step = 0.05;
    ui_label = "Sky light boost";
    ui_tooltip = "Multiplies glow extracted from sky pixels (sun, stars, moon). 1 = unchanged.\n"
                 "Requires working depth access.";
> = 2.0;

uniform float ForegroundBloom <
    ui_category = "Depth";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Foreground bloom";
    ui_tooltip = "Glow drawn over non-sky pixels. 1 = unchanged, 0 = none.\n"
                 "Requires working depth access.";
> = 0.5;

#define BLOOM_TEXEL(level) (1.0 / float2(BUFFER_WIDTH >> (level), BUFFER_HEIGHT >> (level)))

texture Bloom_Mip0Tex { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };
texture Bloom_Mip1Tex { Width = BUFFER_WIDTH >> 2; Height = BUFFER_HEIGHT >> 2; Format = RGBA16F; };
texture Bloom_Mip2Tex { Width = BUFFER_WIDTH >> 3; Height = BUFFER_HEIGHT >> 3; Format = RGBA16F; };
texture Bloom_Mip3Tex { Width = BUFFER_WIDTH >> 4; Height = BUFFER_HEIGHT >> 4; Format = RGBA16F; };
texture Bloom_Mip4Tex { Width = BUFFER_WIDTH >> 5; Height = BUFFER_HEIGHT >> 5; Format = RGBA16F; };
texture Bloom_Mip5Tex { Width = BUFFER_WIDTH >> 6; Height = BUFFER_HEIGHT >> 6; Format = RGBA16F; };
texture Bloom_Mip6Tex { Width = BUFFER_WIDTH >> 7; Height = BUFFER_HEIGHT >> 7; Format = RGBA16F; };

texture Bloom_Up5Tex { Width = BUFFER_WIDTH >> 6; Height = BUFFER_HEIGHT >> 6; Format = RGBA16F; };
texture Bloom_Up4Tex { Width = BUFFER_WIDTH >> 5; Height = BUFFER_HEIGHT >> 5; Format = RGBA16F; };
texture Bloom_Up3Tex { Width = BUFFER_WIDTH >> 4; Height = BUFFER_HEIGHT >> 4; Format = RGBA16F; };
texture Bloom_Up2Tex { Width = BUFFER_WIDTH >> 3; Height = BUFFER_HEIGHT >> 3; Format = RGBA16F; };
texture Bloom_Up1Tex { Width = BUFFER_WIDTH >> 2; Height = BUFFER_HEIGHT >> 2; Format = RGBA16F; };
texture Bloom_Up0Tex { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };

texture Bloom_StarTex { Width = BUFFER_WIDTH >> 2; Height = BUFFER_HEIGHT >> 2; Format = RGBA16F; };

texture Bloom_SceneTex { Width = BUFFER_WIDTH >> 2; Height = BUFFER_HEIGHT >> 2; Format = R16F; MipLevels = 6; };

sampler sBloom_Mip0 { Texture = Bloom_Mip0Tex; };
sampler sBloom_Mip1 { Texture = Bloom_Mip1Tex; };
sampler sBloom_Mip2 { Texture = Bloom_Mip2Tex; };
sampler sBloom_Mip3 { Texture = Bloom_Mip3Tex; };
sampler sBloom_Mip4 { Texture = Bloom_Mip4Tex; };
sampler sBloom_Mip5 { Texture = Bloom_Mip5Tex; };
sampler sBloom_Mip6 { Texture = Bloom_Mip6Tex; };
sampler sBloom_Up5  { Texture = Bloom_Up5Tex; };
sampler sBloom_Up4  { Texture = Bloom_Up4Tex; };
sampler sBloom_Up3  { Texture = Bloom_Up3Tex; };
sampler sBloom_Up2  { Texture = Bloom_Up2Tex; };
sampler sBloom_Up1  { Texture = Bloom_Up1Tex; };
sampler sBloom_Up0  { Texture = Bloom_Up0Tex; };
sampler sBloom_Star { Texture = Bloom_StarTex; };
sampler sBloom_Scene { Texture = Bloom_SceneTex; };

float3 SampleLinear(float2 uv)
{
    return SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, uv).rgb);
}

// Soft threshold on (luminance - LocalContrast * local average). Scales the whole
// color so hue is kept.
float3 ExtractSource(float3 color, float localAverage)
{
    float luma = SSO::Luminance(color);
    float value = max(luma - LocalContrast * localAverage, 0.0);

    float kneeWidth = max(Threshold * BLOOM_KNEE, 1e-4);
    float soft = clamp(value - Threshold + kneeWidth, 0.0, 2.0 * kneeWidth);
    soft = soft * soft / (4.0 * kneeWidth + 1e-4);
    float contribution = max(soft, value - Threshold) / max(luma, 1e-4);
    return color * contribution;
}

// Multiplier on glow extracted from a pixel: SkyLightBoost for sky, 1 otherwise.
float SourceGain(float2 uv)
{
    if (abs(SkyLightBoost - 1.0) < 1e-4)
        return 1.0;
    return SSO::Depth(uv) >= SKY_DEPTH ? SkyLightBoost : 1.0;
}

// Multiplier on glow drawn over a pixel: 1 for sky, ForegroundBloom otherwise.
float DepthScale(float2 uv)
{
    if (ForegroundBloom >= 1.0)
        return 1.0;
    return SSO::Depth(uv) >= SKY_DEPTH ? 1.0 : ForegroundBloom;
}

// 13-tap downsample; texel = source texel size.
float4 Downsample13(sampler s, float2 uv, float2 texel)
{
    float4 a = tex2D(s, uv + texel * float2(-2.0, -2.0));
    float4 b = tex2D(s, uv + texel * float2( 0.0, -2.0));
    float4 c = tex2D(s, uv + texel * float2( 2.0, -2.0));
    float4 d = tex2D(s, uv + texel * float2(-2.0,  0.0));
    float4 e = tex2D(s, uv);
    float4 f = tex2D(s, uv + texel * float2( 2.0,  0.0));
    float4 g = tex2D(s, uv + texel * float2(-2.0,  2.0));
    float4 h = tex2D(s, uv + texel * float2( 0.0,  2.0));
    float4 i = tex2D(s, uv + texel * float2( 2.0,  2.0));
    float4 j = tex2D(s, uv + texel * float2(-1.0, -1.0));
    float4 k = tex2D(s, uv + texel * float2( 1.0, -1.0));
    float4 l = tex2D(s, uv + texel * float2(-1.0,  1.0));
    float4 m = tex2D(s, uv + texel * float2( 1.0,  1.0));

    return (j + k + l + m) * 0.125
         + (a + b + d + e) * 0.03125
         + (b + c + e + f) * 0.03125
         + (d + e + g + h) * 0.03125
         + (e + f + h + i) * 0.03125;
}

// 3x3 tent upsample; texel = source (lower-resolution) texel size.
float4 TentUpsample(sampler s, float2 uv, float2 texel)
{
    float4 sum = tex2D(s, uv + float2(-texel.x, -texel.y));
    sum += tex2D(s, uv + float2( 0.0,     -texel.y)) * 2.0;
    sum += tex2D(s, uv + float2( texel.x, -texel.y));
    sum += tex2D(s, uv + float2(-texel.x,  0.0))     * 2.0;
    sum += tex2D(s, uv)                              * 4.0;
    sum += tex2D(s, uv + float2( texel.x,  0.0))     * 2.0;
    sum += tex2D(s, uv + float2(-texel.x,  texel.y));
    sum += tex2D(s, uv + float2( 0.0,      texel.y)) * 2.0;
    sum += tex2D(s, uv + float2( texel.x,  texel.y));
    return sum * (1.0 / 16.0);
}

// Extra weight for coarse levels. Only big light sources have energy there.
float LevelGain(int level)
{
    return 1.0 + LargeLightGlow * 0.5 * level;
}

// Adds the wider upsampled glow on top of the same-resolution level (level = pyramid level of base).
float4 Merge(float4 base, float4 upsampled, int level)
{
    return base * LevelGain(level) + upsampled * GlowRadius;
}

// Keeps total brightness steady when Radius > 1 (7 levels, weights 1, r, ... r^6).
float GlowNormalization()
{
    float r = GlowRadius;
    if (r <= 1.0)
        return 1.0;
    float weightSum = (pow(r, 7.0) - 1.0) / (r - 1.0);
    return 7.0 / weightSum;
}

// Screen blend (linear light) with the glow softly limited to 0..1, so it never clips.
float3 CompositeGlow(float3 scene, float3 bloom)
{
    float3 limited = 1.0 - exp(-bloom);
    return scene + (1.0 - saturate(scene)) * limited;
}

// Scene luminance at 1/4 res (4 taps cover each 4x4 block). Its mips give the local average.
float PS_SceneLuma(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (LocalContrast <= 0.0)
        return 0.0;
    float2 o = BUFFER_PIXEL_SIZE;
    return 0.25 * (SSO::Luminance(SampleLinear(uv + float2(-o.x, -o.y)))
                 + SSO::Luminance(SampleLinear(uv + float2( o.x, -o.y)))
                 + SSO::Luminance(SampleLinear(uv + float2(-o.x,  o.y)))
                 + SSO::Luminance(SampleLinear(uv + float2( o.x,  o.y))));
}

// Threshold each full-res pixel of a 2x2 block, then combine them, so a
// single-pixel star is not averaged away before thresholding.
float4 PS_Extract(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 o = 0.5 * BUFFER_PIXEL_SIZE;
    float localAverage = 0.0;
    if (LocalContrast > 0.0)
        localAverage = tex2Dlod(sBloom_Scene, float4(uv, 0.0, BLOOM_LOCAL_LEVEL)).r;

    float2 uvA = uv + float2(-o.x, -o.y);
    float2 uvB = uv + float2( o.x, -o.y);
    float2 uvC = uv + float2(-o.x,  o.y);
    float2 uvD = uv + float2( o.x,  o.y);

    float3 a = ExtractSource(SampleLinear(uvA), localAverage) * SourceGain(uvA);
    float3 b = ExtractSource(SampleLinear(uvB), localAverage) * SourceGain(uvB);
    float3 c = ExtractSource(SampleLinear(uvC), localAverage) * SourceGain(uvC);
    float3 d = ExtractSource(SampleLinear(uvD), localAverage) * SourceGain(uvD);

    float3 average = (a + b + c + d) * 0.25;
    float3 peak = max(max(a, b), max(c, d));
    return float4(lerp(average, peak, BLOOM_POINT_LIGHT), 1.0);
}

float4 PS_Down1(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip0, uv, BLOOM_TEXEL(1)); }
float4 PS_Down2(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip1, uv, BLOOM_TEXEL(2)); }
float4 PS_Down3(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip2, uv, BLOOM_TEXEL(3)); }
float4 PS_Down4(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip3, uv, BLOOM_TEXEL(4)); }
float4 PS_Down5(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip4, uv, BLOOM_TEXEL(5)); }
float4 PS_Down6(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Downsample13(sBloom_Mip5, uv, BLOOM_TEXEL(6)); }

// Up5 is the first merge: Mip6 has no level of its own, so LevelGain(6) is applied here.
float4 PS_Up5(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip5, uv), TentUpsample(sBloom_Mip6, uv, BLOOM_TEXEL(7)) * LevelGain(6), 5); }
float4 PS_Up4(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip4, uv), TentUpsample(sBloom_Up5,  uv, BLOOM_TEXEL(6)), 4); }
float4 PS_Up3(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip3, uv), TentUpsample(sBloom_Up4,  uv, BLOOM_TEXEL(5)), 3); }
float4 PS_Up2(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip2, uv), TentUpsample(sBloom_Up3,  uv, BLOOM_TEXEL(4)), 2); }
float4 PS_Up1(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip1, uv), TentUpsample(sBloom_Up2,  uv, BLOOM_TEXEL(3)), 1); }
float4 PS_Up0(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target { return Merge(tex2D(sBloom_Mip0, uv), TentUpsample(sBloom_Up1,  uv, BLOOM_TEXEL(2)), 0); }

// 8 rays (4 axes). Takes the max of falloff-weighted samples along each ray, not
// the sum, so large bright areas do not blow up.
float4 PS_Starburst(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    if (Starburst <= 0.0)
        return 0.0;

    // Tap spacing in 1/4-res texels (4 px each).
    float2 rayStep = BLOOM_TEXEL(2) * (StarburstLength / (4.0 * STARBURST_TAPS));
    float3 streak = 0.0;

    [unroll]
    for (int r = 0; r < 4; r++)
    {
        float angle = r * 0.78539816; // 45 degrees
        float2 dir = float2(cos(angle), sin(angle)) * rayStep;

        [unroll]
        for (int i = 1; i <= STARBURST_TAPS; i++)
        {
            float t = (float)i / (float)STARBURST_TAPS;
            float w = (1.0 - t) * (1.0 - t);
            float3 a = tex2Dlod(sBloom_Mip1, float4(uv + dir * i, 0.0, 0.0)).rgb;
            float3 b = tex2Dlod(sBloom_Mip1, float4(uv - dir * i, 0.0, 0.0)).rgb;
            streak = max(streak, max(a, b) * w);
        }
    }

    return float4(streak, 1.0);
}

float3 PS_Composite(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 scene = SampleLinear(uv);
    float3 glow = tex2D(sBloom_Up0, uv).rgb * GlowNormalization()
                + tex2D(sBloom_Star, uv).rgb * Starburst;
    float3 bloom = glow * BloomTint * Intensity * DepthScale(uv);

    return SSO::LinearToSRGB(CompositeGlow(scene, bloom));
}

technique Bloom < ui_tooltip = "Local-contrast bloom from a mip pyramid, with optional starburst.\n"
                               "Depth access is only needed for Sky light boost and Foreground bloom."; >
{
    pass SceneLuma { VertexShader = PostProcessVS; PixelShader = PS_SceneLuma; RenderTarget = Bloom_SceneTex; }
    pass Extract   { VertexShader = PostProcessVS; PixelShader = PS_Extract;   RenderTarget = Bloom_Mip0Tex; }
    pass Down1     { VertexShader = PostProcessVS; PixelShader = PS_Down1;     RenderTarget = Bloom_Mip1Tex; }
    pass Down2     { VertexShader = PostProcessVS; PixelShader = PS_Down2;     RenderTarget = Bloom_Mip2Tex; }
    pass Down3     { VertexShader = PostProcessVS; PixelShader = PS_Down3;     RenderTarget = Bloom_Mip3Tex; }
    pass Down4     { VertexShader = PostProcessVS; PixelShader = PS_Down4;     RenderTarget = Bloom_Mip4Tex; }
    pass Down5     { VertexShader = PostProcessVS; PixelShader = PS_Down5;     RenderTarget = Bloom_Mip5Tex; }
    pass Down6     { VertexShader = PostProcessVS; PixelShader = PS_Down6;     RenderTarget = Bloom_Mip6Tex; }
    pass Up5       { VertexShader = PostProcessVS; PixelShader = PS_Up5;       RenderTarget = Bloom_Up5Tex; }
    pass Up4       { VertexShader = PostProcessVS; PixelShader = PS_Up4;       RenderTarget = Bloom_Up4Tex; }
    pass Up3       { VertexShader = PostProcessVS; PixelShader = PS_Up3;       RenderTarget = Bloom_Up3Tex; }
    pass Up2       { VertexShader = PostProcessVS; PixelShader = PS_Up2;       RenderTarget = Bloom_Up2Tex; }
    pass Up1       { VertexShader = PostProcessVS; PixelShader = PS_Up1;       RenderTarget = Bloom_Up1Tex; }
    pass Up0       { VertexShader = PostProcessVS; PixelShader = PS_Up0;       RenderTarget = Bloom_Up0Tex; }
    pass Starburst { VertexShader = PostProcessVS; PixelShader = PS_Starburst; RenderTarget = Bloom_StarTex; }
    pass Combine   { VertexShader = PostProcessVS; PixelShader = PS_Composite; }
}
