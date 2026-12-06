#include "ReShade.fxh"
#include "Header.fxh"

// Height fog: analytic integral of exponential density along the view ray
// (Quilez / Frostbite). Distance is linearized depth, so the sliders stay
// in "fraction of the far plane" instead of raw view units.
// Shafts march toward a point you place on the game's sun. The light is
// that pixel's own color. Trees block the march where the depth is not sky.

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

uniform float2 SunScreenPos <
    ui_category = "Light";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
    ui_label = "Sun on screen";
    ui_tooltip = "Drag this onto the bright sun. The game does not provide a sun direction. Empty sky adds no shafts.";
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

float3 LightShafts(float2 uv)
{
    float2 sunUV = saturate(SunScreenPos);
    float3 source = SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, sunUV).rgb);
    // The sun sprite is often brighter than the sky and not at far-plane depth.
    // A normal sky pixel stays under this, so an unplaced marker adds nothing.
    float sourceAmt = smoothstep(0.55, 0.9, SSO::Luminance(source));

    float2 delta = (uv - SunScreenPos) / (float)SHAFT_SAMPLES;
    float2 pos = uv;
    float clear = 0.0;
    float decay = 1.0;
    float weight = 0.0;

    [unroll]
    for (int i = 0; i < SHAFT_SAMPLES; i++)
    {
        pos -= delta;
        float inside = step(0.0, pos.x) * step(pos.x, 1.0) * step(0.0, pos.y) * step(pos.y, 1.0);
        float2 p = saturate(pos);
        float sky = step(SKY_DEPTH - 1e-4, SSO::Depth(p));
        float3 sampleColor = SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, p).rgb);
        float lit = smoothstep(0.55, 0.9, SSO::Luminance(sampleColor));
        // Sky is clear air. The sun counts even when its depth is not the sky.
        // A tree is neither, so it leaves a gap.
        clear += max(sky, lit) * decay * inside;
        weight += decay;
        decay *= ShaftDecay;
    }

    return source * sourceAmt * (clear / max(weight, 1e-4));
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

    scene = lerp(scene, scatter, saturate(1.0 - exp(-optical)));
    if (ShaftScale > 0.0)
        scene += LightShafts(uv) * ShaftScale * saturate(path);

    return SSO::LinearToSRGB(saturate(scene));
}

technique VolumetricFog <
    ui_tooltip = "Height fog plus shafts from the game's sun. Drag Sun on screen onto it. Trees block the shafts.";
>
{
    pass Apply
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Volumetrics;
    }
}
