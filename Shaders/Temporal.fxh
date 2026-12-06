// History blend helpers (no motion vectors — same UV reprojection).

#ifndef TEMPORAL_FXH
#define TEMPORAL_FXH

#include "ReShade.fxh"
#include "Header.fxh"

namespace SSO
{
    float TemporalWeight(float currDepth, float histDepth, float threshold)
    {
        float dz = abs(currDepth - histDepth);
        return saturate(1.0 - dz / max(threshold, 1e-5));
    }

    float BlendHistory(float curr, float hist, float weight, float blend)
    {
        return lerp(curr, hist, blend * weight);
    }
}

#endif