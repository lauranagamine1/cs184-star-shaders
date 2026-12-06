// AntiAliasing.fx: single-pass, FXAA-style post-process anti-aliasing.
//
// ReShade only receives the completed frame, so this effect cannot take true
// geometry coverage samples like MSAA or supersampling. Instead, it detects
// high-contrast luminance edges and shifts the final sample across each edge.

#include "ReShade.fxh"
#include "Header.fxh"

#ifndef FXAA_SEARCH_STEPS
    #define FXAA_SEARCH_STEPS 8
#endif

uniform float EdgeThreshold <
    ui_type = "slider";
    ui_min = 0.0312; ui_max = 0.333; ui_step = 0.001;
    ui_label = "Relative edge threshold";
    ui_tooltip = "Required contrast relative to the neighborhood's brightest pixel.\n"
                 "Lower values smooth more edges but may soften texture detail.";
> = 0.125;

uniform float MinEdgeThreshold <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 0.0833; ui_step = 0.0005;
    ui_label = "Minimum edge threshold";
    ui_tooltip = "Stops small luminance changes in dark or flat regions from being treated as edges.";
> = 0.0312;

uniform float SubpixelStrength <
    ui_type = "slider";
    ui_min = 0.0; ui_max = 1.0; ui_step = 0.01;
    ui_label = "Subpixel smoothing";
    ui_tooltip = "Additional smoothing for features smaller than one pixel.";
> = 0.75;

uniform bool ShowEdges <
    ui_label = "Show detected edges";
    ui_tooltip = "Debug view: red = horizontal edge, blue = vertical edge.";
> = false;

float3 SampleLinear(float2 uv)
{
    float3 encoded = tex2D(ReShade::BackBuffer, saturate(uv)).rgb;
    return SSO::SRGBToLinear(encoded);
}

float SampleLuminance(float2 uv)
{
    return SSO::Luminance(SampleLinear(uv));
}

float3 PS_AntiAliasing(float4 pos : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float2 px = BUFFER_PIXEL_SIZE;

    float3 colorM = SampleLinear(uv);
    float lumaM = SSO::Luminance(colorM);
    float lumaN = SampleLuminance(uv + float2(0.0, -px.y));
    float lumaS = SampleLuminance(uv + float2(0.0,  px.y));
    float lumaW = SampleLuminance(uv + float2(-px.x, 0.0));
    float lumaE = SampleLuminance(uv + float2( px.x, 0.0));
    float lumaNW = SampleLuminance(uv + float2(-px.x, -px.y));
    float lumaNE = SampleLuminance(uv + float2( px.x, -px.y));
    float lumaSW = SampleLuminance(uv + float2(-px.x,  px.y));
    float lumaSE = SampleLuminance(uv + float2( px.x,  px.y));

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaW, lumaE)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaW, lumaE)));
    float contrast = lumaMax - lumaMin;
    float threshold = max(MinEdgeThreshold, lumaMax * EdgeThreshold);

    if (contrast < threshold)
    {
        if (ShowEdges)
            return 0.0;

        return SSO::LinearToSRGB(colorM);
    }

    // Estimate whether the edge itself runs horizontally or vertically. The
    // diagonal samples stabilize the decision around corners and slanted lines.
    float horizontalScore =
        2.0 * abs(lumaN + lumaS - 2.0 * lumaM) +
        abs(lumaNW + lumaSW - 2.0 * lumaW) +
        abs(lumaNE + lumaSE - 2.0 * lumaE);

    float verticalScore =
        2.0 * abs(lumaW + lumaE - 2.0 * lumaM) +
        abs(lumaNW + lumaNE - 2.0 * lumaN) +
        abs(lumaSW + lumaSE - 2.0 * lumaS);

    bool isHorizontal = horizontalScore >= verticalScore;

    if (ShowEdges)
    {
        float strength = saturate(contrast / max(threshold, 1e-5));
        return isHorizontal ? float3(strength, 0.0, 0.0)
                            : float3(0.0, 0.0, strength);
    }

    // A horizontal edge changes most strongly north/south; a vertical edge
    // changes most strongly east/west. Choose the steeper side of the edge.
    float lumaPositive = isHorizontal ? lumaS : lumaE;
    float lumaNegative = isHorizontal ? lumaN : lumaW;
    float gradientPositive = abs(lumaPositive - lumaM);
    float gradientNegative = abs(lumaNegative - lumaM);

    float2 normalStep = isHorizontal ? float2(0.0, px.y)
                                     : float2(px.x, 0.0);
    float gradient;
    float localAverage;

    if (gradientPositive < gradientNegative)
    {
        normalStep = -normalStep;
        gradient = gradientNegative;
        localAverage = 0.5 * (lumaM + lumaNegative);
    }
    else
    {
        gradient = gradientPositive;
        localAverage = 0.5 * (lumaM + lumaPositive);
    }

    // Search both ways along the edge for its endpoints. Pixels near a short
    // or diagonal edge receive a larger subpixel offset than pixels in its
    // uniform middle.
    float2 alongStep = isHorizontal ? float2(px.x, 0.0)
                                    : float2(0.0, px.y);
    float2 edgeUV = uv + normalStep * 0.5;
    float2 uvNegative = edgeUV - alongStep;
    float2 uvPositive = edgeUV + alongStep;

    float deltaNegative = SampleLuminance(uvNegative) - localAverage;
    float deltaPositive = SampleLuminance(uvPositive) - localAverage;
    float searchThreshold = 0.25 * gradient;
    bool reachedNegative = abs(deltaNegative) >= searchThreshold;
    bool reachedPositive = abs(deltaPositive) >= searchThreshold;

    [unroll]
    for (int i = 0; i < FXAA_SEARCH_STEPS; i++)
    {
        // Keep walking only until the edge ends. No if/break: ReShade cannot unroll those.
        float walkNeg = reachedNegative ? 0.0 : 1.0;
        float walkPos = reachedPositive ? 0.0 : 1.0;
        uvNegative -= alongStep * walkNeg;
        uvPositive += alongStep * walkPos;
        deltaNegative = SampleLuminance(uvNegative) - localAverage;
        deltaPositive = SampleLuminance(uvPositive) - localAverage;
        reachedNegative = reachedNegative || abs(deltaNegative) >= searchThreshold;
        reachedPositive = reachedPositive || abs(deltaPositive) >= searchThreshold;
    }

    float distanceNegative = isHorizontal ? uv.x - uvNegative.x
                                          : uv.y - uvNegative.y;
    float distancePositive = isHorizontal ? uvPositive.x - uv.x
                                          : uvPositive.y - uv.y;
    bool useNegative = distanceNegative < distancePositive;
    float nearestDistance = min(distanceNegative, distancePositive);
    float edgeLength = max(distanceNegative + distancePositive, 1e-5);
    float edgeOffset = 0.5 - nearestDistance / edgeLength;

    // Do not offset toward an endpoint whose luminance variation is on the
    // same side of the local average as the center pixel.
    float nearestDelta = useNegative ? deltaNegative : deltaPositive;
    bool centerIsBelowAverage = lumaM < localAverage;
    bool endpointIsBelowAverage = nearestDelta < 0.0;
    if (centerIsBelowAverage == endpointIsBelowAverage)
        edgeOffset = 0.0;

    // Smooth isolated subpixel features using the neighborhood average. This
    // is combined with, rather than added to, the geometric edge offset.
    float neighborhoodAverage =
        (2.0 * (lumaN + lumaS + lumaW + lumaE) +
         lumaNW + lumaNE + lumaSW + lumaSE) / 12.0;
    float subpixel = saturate(abs(neighborhoodAverage - lumaM) / max(contrast, 1e-5));
    subpixel = smoothstep(0.0, 1.0, subpixel);
    subpixel = subpixel * subpixel * SubpixelStrength;

    float finalOffset = max(edgeOffset, subpixel);
    float3 filtered = SampleLinear(uv + normalStep * finalOffset);
    return SSO::LinearToSRGB(filtered);
}

technique AntiAliasing <
    ui_tooltip = "FXAA-style post-process anti-aliasing.\n"
                 "Uses only the color buffer; no depth access is required.";
>
{
    pass FXAA
    {
        VertexShader = PostProcessVS;
        PixelShader = PS_AntiAliasing;
    }
}
