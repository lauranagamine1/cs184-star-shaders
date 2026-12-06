// DepthOfField.fx: depth of field with autofocus and a half-resolution gather-based bokeh blur.
//
// Passes:
//   Focus       1x1   pick the in-focus depth span (autofocus or manual), smoothed over time
//   StoreFocus  1x1   keep this frame's focus for next frame's smoothing
//   CoC         full  linear color + signed circle of confusion (blur radius) in alpha
//   Downsample  half  CoC-weighted 2x2 average, so sharp pixels don't leak into the blur
//   Gather      half  bokeh blur: golden-angle spiral of DOF_SAMPLES taps
//   PostFilter  half  small tent blur that fills the gaps between spiral taps
//   Composite   full  blend the sharp image with the upsampled blur by CoC

#include "ReShade.fxh"
#include "Header.fxh"

#ifndef DOF_SAMPLES
    #define DOF_SAMPLES 64
#endif

// Autofocus checks a DOF_FOCUS_GRID x DOF_FOCUS_GRID grid of depths.
#ifndef DOF_FOCUS_GRID
    #define DOF_FOCUS_GRID 7
#endif

uniform float frametime < source = "frametime"; >;

uniform bool AutoFocus <
    ui_category = "Focus";
    ui_label = "Autofocus";
    ui_tooltip = "Focus on the nearest object inside the focus area\n"
                 "(the horse, with the default third-person camera).";
> = true;

uniform float SubjectDepth <
    ui_category = "Focus";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 3.0;
    ui_label = "Subject depth";
    ui_tooltip = "Autofocus also keeps sharp whatever in the focus area is up to this much\n"
                 "farther than the nearest point (as a fraction of its distance), so the\n"
                 "rider stays sharp behind the horse's head in a front view.\n"
                 "0 = focus on the nearest point only.";
> = 1.0;

uniform float2 FocusPoint <
    ui_category = "Focus";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.001;
    ui_label = "Focus point";
    ui_tooltip = "Screen position autofocus looks at (0,0 = top left).\n"
                 "'Show focus' draws the area as a yellow box.";
> = float2(0.5, 0.55);

uniform float FocusArea <
    ui_category = "Focus";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 0.25;
    ui_label = "Focus area size";
    ui_tooltip = "Half-size of the square autofocus searches, as a fraction of screen height.";
> = 0.06;

uniform float FocusSmoothing <
    ui_category = "Focus";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 2.0;
    ui_label = "Focus smoothing (s)";
    ui_tooltip = "How long autofocus takes to settle. 0 = instant.";
> = 0.25;

uniform float FocusDistance <
    ui_category = "Focus";
    ui_type = "drag";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.0005;
    ui_label = "Manual focus distance";
    ui_tooltip = "Used when autofocus is off. Linearized depth (0 = near, 1 = far).";
> = 0.05;

uniform float FocusRange <
    ui_category = "Focus";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 2.0;
    ui_label = "Focus range";
    ui_tooltip = "Depth band that stays fully sharp, as a fraction of the focus distance.\n"
                 "0.5 keeps everything from 0.5x to 1.5x the focus distance sharp.";
> = 0.3;

uniform float BlurStrength <
    ui_category = "Blur";
    ui_type = "slider";
    ui_min = 0.0; ui_max = 10.0;
    ui_label = "Blur strength";
    ui_tooltip = "Aperture size: how fast blur grows away from the focus distance.";
> = 2.5;

uniform float MaxBlur <
    ui_category = "Blur";
    ui_type = "slider";
    ui_min = 1.0; ui_max = 64.0;
    ui_label = "Max blur radius (px)";
    ui_tooltip = "Largest blur radius. Raise DOF_SAMPLES if large values look grainy.";
> = 24.0;

uniform bool ShowFocus <
    ui_category = "Debug";
    ui_label = "Show focus";
    ui_tooltip = "Orange = near blur, blue = far blur, gray = in focus.\n"
                 "Yellow box = autofocus area.";
> = false;

// Focus span: x = nearest in-focus depth, y = farthest.
texture DOF_FocusTex     { Width = 1; Height = 1; Format = RG32F; };
texture DOF_FocusPrevTex { Width = 1; Height = 1; Format = RG32F; };
texture DOF_ColorCoCTex  { Width = BUFFER_WIDTH;      Height = BUFFER_HEIGHT;      Format = RGBA16F; };
texture DOF_DownTex      { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };
texture DOF_GatherTex    { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };
texture DOF_BlurTex      { Width = BUFFER_WIDTH >> 1; Height = BUFFER_HEIGHT >> 1; Format = RGBA16F; };

sampler sDOF_Focus     { Texture = DOF_FocusTex; };
sampler sDOF_FocusPrev { Texture = DOF_FocusPrevTex; };
sampler sDOF_ColorCoC  { Texture = DOF_ColorCoCTex; };
sampler sDOF_Down      { Texture = DOF_DownTex; };
sampler sDOF_Gather    { Texture = DOF_GatherTex; };
sampler sDOF_Blur      { Texture = DOF_BlurTex; };

float2 FocusHalfSize()
{
    return float2(FocusArea * BUFFER_HEIGHT * BUFFER_RCP_WIDTH, FocusArea);
}

// Signed CoC in full-res pixels: negative = in front of focus, positive = behind.
// Everything inside the focus span (widened by FocusRange) is sharp.
// Monotonic in depth, so comparing signed CoCs also compares depths.
float ComputeCoC(float depth, float2 focus)
{
    float nearEdge = focus.x * (1.0 - FocusRange);
    float farEdge  = focus.y * (1.0 + FocusRange);
    float diff = depth < nearEdge ? depth - nearEdge : max(depth - farEdge, 0.0);
    float t = abs(diff) / max(depth, 1e-5);
    return sign(diff) * saturate(t * BlurStrength) * MaxBlur;
}

float AutoFocusSample(int x, int y, float2 halfSize)
{
    float2 t = float2(x, y) / (DOF_FOCUS_GRID - 1) * 2.0 - 1.0;
    return SSO::Depth(saturate(FocusPoint + t * halfSize));
}

float2 PS_Focus(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 target = FocusDistance.xx;

    if (AutoFocus)
    {
        // Nearest depth in the area: the horse is in front of the scenery behind it,
        // so this locks onto the horse instead of the ground or sky between its legs.
        float2 halfSize = FocusHalfSize();
        float nearest = 1.0;

        [unroll]
        for (int y = 0; y < DOF_FOCUS_GRID; y++)
        {
            [unroll]
            for (int x = 0; x < DOF_FOCUS_GRID; x++)
                nearest = min(nearest, AutoFocusSample(x, y, halfSize));
        }

        // Farthest depth that still belongs to the subject. From the front the
        // horse's head is nearest and the rider is behind it; without this the
        // rider falls outside the sharp band. Distant scenery is past the cutoff.
        float cutoff = nearest * (1.0 + SubjectDepth);
        float farthest = nearest;

        [unroll]
        for (int y2 = 0; y2 < DOF_FOCUS_GRID; y2++)
        {
            [unroll]
            for (int x2 = 0; x2 < DOF_FOCUS_GRID; x2++)
            {
                float d = AutoFocusSample(x2, y2, halfSize);
                if (d <= cutoff)
                    farthest = max(farthest, d);
            }
        }

        target = float2(nearest, farthest);
    }

    float2 prev = tex2D(sDOF_FocusPrev, float2(0.5, 0.5)).xy;
    float k = (AutoFocus && FocusSmoothing > 0.0)
            ? 1.0 - exp(-frametime * 0.001 / FocusSmoothing)
            : 1.0;
    return lerp(prev, target, k);
}

float2 PS_StoreFocus(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    return tex2D(sDOF_Focus, float2(0.5, 0.5)).xy;
}

float4 PS_CoC(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 focus = tex2D(sDOF_Focus, float2(0.5, 0.5)).xy;
    float3 color = SSO::SRGBToLinear(tex2D(ReShade::BackBuffer, uv).rgb);
    return float4(color, ComputeCoC(SSO::Depth(uv), focus));
}

float4 PS_Downsample(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 o = BUFFER_PIXEL_SIZE * 0.5;
    float4 s0 = tex2Dlod(sDOF_ColorCoC, float4(uv + float2(-o.x, -o.y), 0.0, 0.0));
    float4 s1 = tex2Dlod(sDOF_ColorCoC, float4(uv + float2( o.x, -o.y), 0.0, 0.0));
    float4 s2 = tex2Dlod(sDOF_ColorCoC, float4(uv + float2(-o.x,  o.y), 0.0, 0.0));
    float4 s3 = tex2Dlod(sDOF_ColorCoC, float4(uv + float2( o.x,  o.y), 0.0, 0.0));

    // Weight by blur size so in-focus pixels (the horse) don't get smeared into
    // the blurred background around them. The composite pass restores them sharp.
    float4 w = float4(abs(s0.a), abs(s1.a), abs(s2.a), abs(s3.a)) + 1e-3;
    float3 color = (s0.rgb * w.x + s1.rgb * w.y + s2.rgb * w.z + s3.rgb * w.w)
                 / (w.x + w.y + w.z + w.w);

    // Keep the largest blur (signed) so blurred edges aren't shrunk.
    float cocMax = max(max(s0.a, s1.a), max(s2.a, s3.a));
    float cocMin = min(min(s0.a, s1.a), min(s2.a, s3.a));
    float coc = cocMax >= -cocMin ? cocMax : cocMin;

    return float4(color, coc);
}

// rgb = blurred color, a = how much near-field blur covers this pixel.
float4 PS_Gather(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 center = tex2D(sDOF_Down, uv);
    float centerSize = abs(center.a);

    float3 acc = center.rgb;
    float total = 1.0;
    float nearHits = 0.0;

    [unroll]
    for (int i = 0; i < DOF_SAMPLES; i++)
    {
        float radius = MaxBlur * sqrt((i + 0.5) / DOF_SAMPLES);
        float angle = i * 2.39996323;
        float2 offset = float2(cos(angle), sin(angle)) * radius * BUFFER_PIXEL_SIZE;

        float4 s = tex2Dlod(sDOF_Down, float4(uv + offset, 0.0, 0.0));
        float size = abs(s.a);

        // Background can't bleed over a sharper foreground.
        if (s.a > center.a)
            size = min(size, centerSize * 2.0);

        // Sample contributes only if its blur disk reaches this pixel.
        // Half-res texels are 2 px wide, so fade over +-1 px.
        float w = smoothstep(radius - 1.0, radius + 1.0, size);
        acc += lerp(acc / total, s.rgb, w);
        total += 1.0;
        nearHits += s.a < 0.0 ? w : 0.0;
    }

    return float4(acc / total, saturate(2.0 * nearHits / DOF_SAMPLES));
}

float4 PS_PostFilter(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    // Four bilinear taps half a half-res texel out = 3x3 tent filter.
    float2 o = BUFFER_PIXEL_SIZE;
    float4 c = tex2D(sDOF_Gather, uv + float2(-o.x, -o.y))
             + tex2D(sDOF_Gather, uv + float2( o.x, -o.y))
             + tex2D(sDOF_Gather, uv + float2(-o.x,  o.y))
             + tex2D(sDOF_Gather, uv + float2( o.x,  o.y));
    return c * 0.25;
}

float3 PS_Composite(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 sharp = tex2D(sDOF_ColorCoC, uv);
    float size = abs(sharp.a);

    if (ShowFocus)
    {
        float luma = SSO::Luminance(sharp.rgb);
        float3 tint = sharp.a < 0.0 ? float3(1.0, 0.5, 0.0) : float3(0.0, 0.4, 1.0);
        float3 c = lerp(luma.xxx, tint, size / MaxBlur);

        if (AutoFocus)
        {
            float2 halfSize = FocusHalfSize();
            float2 d = abs(uv - FocusPoint);
            float2 edgePx = abs(d - halfSize) * BUFFER_SCREEN_SIZE;
            bool inX = d.x <= halfSize.x;
            bool inY = d.y <= halfSize.y;
            if ((edgePx.x < 1.5 && inY) || (edgePx.y < 1.5 && inX))
                c = float3(1.0, 1.0, 0.0);
        }
        return SSO::LinearToSRGB(c);
    }

    float4 blur = tex2D(sDOF_Blur, uv);

    // Fade the blur in over 1-3 px of CoC. Near-field blur (blur.a) also spreads
    // over sharp pixels behind it, like out-of-focus grass in front of the horse.
    float f = max(smoothstep(1.0, 3.0, size), blur.a);
    return SSO::LinearToSRGB(lerp(sharp.rgb, blur.rgb, f));
}

technique DepthOfField < ui_tooltip = "Depth of field with autofocus and a gather-based bokeh blur.\n"
                                      "Requires working depth access."; >
{
    pass Focus
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Focus;
        RenderTarget = DOF_FocusTex;
    }
    pass StoreFocus
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_StoreFocus;
        RenderTarget = DOF_FocusPrevTex;
    }
    pass CoC
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_CoC;
        RenderTarget = DOF_ColorCoCTex;
    }
    pass Downsample
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Downsample;
        RenderTarget = DOF_DownTex;
    }
    pass Gather
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Gather;
        RenderTarget = DOF_GatherTex;
    }
    pass PostFilter
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_PostFilter;
        RenderTarget = DOF_BlurTex;
    }
    pass Composite
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_Composite;
    }
}
