#ifndef WI_AURORA_HF
#define WI_AURORA_HF
#include "globals.hlsli"

// VoxelSandbox: the aurora of the sky (docs/LORE_TECH_PLAN.md §5.1). aurora_lutCS draws it into a hemi-octahedral map of
//	the upper half of the sky (ShaderWeather::texture_aurora) a few times a second; the sky reads it once per pixel,
//	before the clouds are laid over it. So it lies at infinity for both eyes, the clouds cover it, the water mirrors it
//	and the probe of the sky takes its light into the night.

// The map of a direction (y up, y >= 0) and back, as the cloud map does it but in full precision near the horizon
float2 aurora_encode(float3 V)
{
	const float3 v = V.xzy;
	const float2 p = v.xy / (abs(v.x) + abs(v.y) + max(v.z, 0));
	return float2(p.x + p.y, p.x - p.y) * 0.5 + 0.5;
}
float3 aurora_decode(float2 uv)
{
	const float2 e = uv * 2 - 1;
	const float2 t = float2(e.x + e.y, e.x - e.y) * 0.5;
	return normalize(float3(t, 1 - abs(t.x) - abs(t.y))).xzy;
}

// The light of the aurora in a direction of the sky
float3 GetAuroraLight(float3 V)
{
	const ShaderWeather weather = GetWeather();
	[branch]
	if (weather.texture_aurora < 0 || V.y <= 0)
		return 0;
	const float3 light = bindless_textures[descriptor_index(weather.texture_aurora)].SampleLevel(sampler_linear_clamp, aurora_encode(V), 0).rgb;
	return light * weather.aurora_light;
}

#endif // WI_AURORA_HF
