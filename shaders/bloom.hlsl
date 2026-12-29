#include "include/interstage.hlsli"
#include "include/post.hlsli"

float3 softThreshold(float3 c, float threshold, float knee) {
    float br = max(c.r, max(c.g, c.b));
    float soft = clamp(br - threshold + knee, 0.0, 2.0 * knee);
    soft = (soft * soft) / max(4.0 * knee, 1e-4);
    float contrib = max(soft, br - threshold) / max(br, 1e-4);
    return c * max(contrib, 0.0);
}

float3 extractTap(float3 s) {
    s = clamp(s, 0.0, 16.0);
    return softThreshold(s, 0.55, 0.40);
}

float4 bloomExtractPs(SkyV i) : SV_Target {
    float tw, th;
    hdrScene.GetDimensions(tw, th);
    float2 t = 1.0 / max(float2(tw, th), 1.0);
    float3 c = 0.25 * (
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb) +
        extractTap(hdrScene.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb)
    );
    return float4(c, 1.0);
}

float4 bloomDownsamplePs(SkyV i) : SV_Target {
    float tw, th;
    bloomTex.GetDimensions(tw, th);
    float2 t = 1.0 / max(float2(tw, th), 1.0);
    float3 c = 0.25 * (
        bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb +
        bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb
    );
    return float4(c, 1.0);
}

float4 bloomUpsamplePs(SkyV i) : SV_Target {
    float tw, th;
    bloomTex.GetDimensions(tw, th);
    float2 t = 1.5 / max(float2(tw, th), 1.0);
    float3 c =
          bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x, -t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( 0.0, -t.y), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x, -t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  0.0), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv,                       0).rgb * 4.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  0.0), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2(-t.x,  t.y), 0).rgb * 1.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( 0.0,  t.y), 0).rgb * 2.0
        + bloomTex.SampleLevel(lutSampler, i.uv + float2( t.x,  t.y), 0).rgb * 1.0;
    return float4(c * (1.0 / 16.0), 1.0);
}
