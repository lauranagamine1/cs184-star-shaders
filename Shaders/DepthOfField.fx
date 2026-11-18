// DepthOfField.fx: depth of field with adjustable focus and a gather-based bokeh blur.

#include "ReShade.fxh"
#include "Header.fxh"

#ifndef DOF_SAMPLES
    #define DOF_SAMPLES 64
#endif

uniform float FocusDistance <
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.0005;
    ui_label = "Focus distance";
    ui_tooltip = "Linearized depth that stays sharp (0 = near, 1 = far).\n"
                 "Use 'Show focus' to find the right value.";
> = 0.05;

uniform float FocusRange <
    ui_type = "drag";
    ui_min = 0.0; ui_max = 0.5; ui_step = 0.0005;
    ui_label = "Focus range";
    ui_tooltip = "Depth band around the focus distance that stays fully sharp.";
> = 0.005;

uniform float BlurStrength <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 10.0;
    ui_label = "Blur strength";
    ui_tooltip = "Aperture size: how fast blur grows away from the focus distance.";
> = 1.0;

uniform float MaxBlur <
    ui_type = "slider";
    ui_min = 1.0; ui_max = 32.0;
    ui_label = "Max blur radius (px)";
> = 12.0;

uniform bool ShowFocus <
    ui_label = "Show focus";
    ui_tooltip = "Orange = near blur, blue = far blur, gray = in focus.";
> = false;

texture DOF_ColorCoCTex { Width = BUFFER_WIDTH; Height = BUFFER_HEIGHT; Format = RGBA16F; };
sampler sDOF_ColorCoC { Texture = DOF_ColorCoCTex; };

// Signed CoC in pixels: negative = in front of focus, positive = behind.
// Monotonic in depth, so comparing signed CoCs also compares depths.
float ComputeCoC(float depth)
{
    float diff = depth - FocusDistance;
    float t = max(abs(diff) - FocusRange, 0.0) / max(depth, 1e-5);
    return sign(diff) * saturate(t * BlurStrength) * MaxBlur;
}

float4 PS_CoC(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float3 color = SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, uv).rgb);
    return float4(color, ComputeCoC(SSO::Depth(uv)));
}

float3 PS_Gather(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 center = tex2D(sDOF_ColorCoC, uv);
    float centerSize = abs(center.a);

    if (ShowFocus)
    {
        float luma = SSO::Luminance(center.rgb);
        float k = centerSize / MaxBlur;
        float3 tint = center.a < 0.0 ? float3(1.0, 0.5, 0.0) : float3(0.0, 0.4, 1.0);
        return SSO::LinearToSRGB(lerp(luma.xxx, tint, k));
    }

    float3 acc = center.rgb;
    float total = 1.0;

    [unroll]
    for (int i = 0; i < DOF_SAMPLES; i++)
    {
        float radius = MaxBlur * sqrt((i + 0.5) / DOF_SAMPLES);
        float angle = i * 2.39996323;
        float2 offset = float2(cos(angle), sin(angle)) * radius * BUFFER_PIXEL_SIZE;

        float4 s = tex2Dlod(sDOF_ColorCoC, float4(uv + offset, 0.0, 0.0));
        float size = abs(s.a);

        // Background can't bleed over a sharper foreground.
        if (s.a > center.a)
            size = min(size, centerSize * 2.0);

        // Sample contributes only if its blur disk reaches this pixel.
        float w = smoothstep(radius - 0.5, radius + 0.5, size);
        acc += lerp(acc / total, s.rgb, w);
        total += 1.0;
    }

    return SSO::LinearToSRGB(acc / total);
}

technique DepthOfField < ui_tooltip = "Depth of field with a gather-based bokeh blur.\n"
                                      "Requires working depth access."; >
{
    pass CoC
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_CoC;
        RenderTarget = DOF_ColorCoCTex;
    }
    pass Gather
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Gather;
    }
}
