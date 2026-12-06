#include "ReShade.fxh"
#include "Header.fxh"

uniform int StarGradeLook <
    ui_type = "combo";
    ui_label = "Color grading look";
    ui_items = "Identity\0Golden Hour\0Cool Dusk\0Classic Film\0";
> = 1;

uniform float StarGradeStrength <
    ui_type = "slider";
    ui_label = "Color grading strength";
    ui_min = 0.0;
    ui_max = 1.0;
    ui_step = 0.01;
> = 0.75;

// Each look occupies 32 rows. Blue slices are laid out horizontally.
// 0 identity, 1 golden hour, 2 cool dusk, 3 classic film (lifted teal shadows, warm highlights).
texture2D StarGradeLUT < source = "StarGradeLUT.png"; >
{
    Width = 1024;
    Height = 128;
    Format = RGBA8;
};

sampler2D StarGradeSampler
{
    Texture = StarGradeLUT;
    AddressU = CLAMP;
    AddressV = CLAMP;
    MinFilter = LINEAR;
    MagFilter = LINEAR;
    MipFilter = POINT;
    SRGBTexture = false;
};

float4 StarGradePS(float4 position : SV_Position, float2 uv : TEXCOORD) : SV_Target
{
    float4 original = tex2D(ReShade::BackBuffer, uv);
    float3 grid = saturate(original.rgb) * 31.0;

    // Red and green locate the color within each blue slice.
    float slice = floor(grid.b);
    float nextSlice = min(slice + 1.0, 31.0);
    float row = float(StarGradeLook) * 32.0 + grid.g + 0.5;
    float2 textureSize = float2(1024.0, 128.0);

    float2 uv0 = float2(slice * 32.0 + grid.r + 0.5, row) / textureSize;
    float2 uv1 = float2(nextSlice * 32.0 + grid.r + 0.5, row) / textureSize;

    // Interpolate between the two blue slices, then apply the strength slider.
    float3 low = tex2D(StarGradeSampler, uv0).rgb;
    float3 high = tex2D(StarGradeSampler, uv1).rgb;
    float3 graded = lerp(low, high, frac(grid.b));
    return float4(lerp(original.rgb, graded, StarGradeStrength), original.a);
}

technique StarColorGrading
{
    pass ColorGrade
    {
        VertexShader = PostProcessVS;
        PixelShader = StarGradePS;
        SRGBWriteEnable = false;
    }
}
