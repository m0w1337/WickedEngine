#include "globals.hlsli"
#include "auroraHF.hlsli"
#include "ShaderInterop_Postprocess.h"

// VoxelSandbox: draws the aurora into its hemi-octahedral map (see auroraHF.hlsli).
//	The aurora is a few curtains of light that hang from about 100 km up to 300 km over an oval line far in the north
//	(+z; x is east). Each texel follows its direction up through that layer and adds up the light of the curtains it
//	passes, so the curtains bend with the perspective, grow brighter where the view runs along them near the horizon
//	and meet in a crown overhead when the oval lies above the player. The light is green at the sharp lower edge and
//	violet or red towards the thin top; rays run up the curtains because their pattern depends on the place only.
//	The four stages (ShaderWeather::aurora_stage, docs/LORE.md §3), smoothly in between:
//		1	a faint veil low over the northern horizon
//		2	calm emerald bands in the northern sky, violet above
//		3	moving blue-violet arcs high up, with folds of rays
//		4	pulsing red-white cascades from the zenith

PUSHCONSTANT(postprocess, PostProcess); // params0.x: which of the params0.y parts of the rows of tiles this drawing does
RWTexture2D<float3> output : register(u0);

static const uint AURORA_STAGES = 5; // 0 is none
// The colors at the lower edge, in the middle and at the top of a curtain
static const float3 STAGE_LOW[AURORA_STAGES] = { float3(0.10, 0.70, 0.45), float3(0.10, 0.70, 0.45), float3(0.30, 0.55, 0.85), float3(0.20, 0.90, 0.60), float3(1.00, 0.90, 0.95) };
static const float3 STAGE_MID[AURORA_STAGES] = { float3(0.10, 0.75, 0.45), float3(0.10, 0.75, 0.45), float3(0.08, 1.00, 0.42), float3(0.32, 0.34, 1.00), float3(1.00, 0.28, 0.36) };
static const float3 STAGE_TOP[AURORA_STAGES] = { float3(0.25, 0.20, 0.55), float3(0.25, 0.20, 0.55), float3(0.50, 0.16, 0.85), float3(0.75, 0.18, 1.00), float3(0.90, 0.08, 0.22) };
// light, the distance of the oval to the north (km), the distance between the curtains (km), their thickness (km)
static const float4 STAGE_SHAPE[AURORA_STAGES] = {
	float4(0.00, 1250, 160, 140),
	float4(0.20, 1250, 160, 140),
	float4(1.00, 520, 110, 16),
	float4(2.60, 170, 80, 9),
	float4(2.40, 0, 60, 7),
};
// how strong the rays are, how much the curtains wave (km), how fast they move, how strongly they pulse
static const float4 STAGE_MOTION[AURORA_STAGES] = {
	float4(0.00, 40, 0.2, 0.0),
	float4(0.00, 40, 0.2, 0.0),
	float4(0.25, 70, 0.4, 0.0),
	float4(0.75, 120, 1.3, 0.15),
	float4(0.90, 170, 2.2, 0.75),
};
// the height of the lower edge (km) and how fast the light thins out above it (km)
static const float2 STAGE_HEIGHT[AURORA_STAGES] = { float2(110, 45), float2(110, 45), float2(105, 55), float2(100, 70), float2(92, 95) };

static const float PLANET_RADIUS = 6371; // km
static const float LAYER_BOTTOM = 85, LAYER_TOP = 330; // km
static const uint STEPS = 32;

[numthreads(8, 8, 1)]
void main(uint3 DTid : SV_DispatchThreadID, uint3 Gid : SV_GroupID, uint3 GTid : SV_GroupThreadID)
{
	const uint2 size = postprocess.resolution;
	const uint slices = max(1u, (uint)postprocess.params0.y);
	const uint2 texel = uint2(DTid.x, (Gid.y * slices + (uint)postprocess.params0.x) * 8 + GTid.y);
	if (any(texel >= size))
		return;
	const float3 V = aurora_decode((float2(texel) + 0.5) * postprocess.resolution_rcp);
	const ShaderWeather weather = GetWeather();

	const float stage = clamp(weather.aurora_stage, 0, AURORA_STAGES - 1);
	const uint a = (uint)stage;
	const uint b = min(a + 1, AURORA_STAGES - 1);
	const float f = stage - a;
	const float3 low = lerp(STAGE_LOW[a], STAGE_LOW[b], f);
	const float3 mid = lerp(STAGE_MID[a], STAGE_MID[b], f);
	const float3 top = lerp(STAGE_TOP[a], STAGE_TOP[b], f);
	const float4 shape = lerp(STAGE_SHAPE[a], STAGE_SHAPE[b], f);
	const float4 motion = lerp(STAGE_MOTION[a], STAGE_MOTION[b], f);
	const float2 height = lerp(STAGE_HEIGHT[a], STAGE_HEIGHT[b], f);
	const float oval = shape.y, spacing = shape.z, width = shape.w;
	const float rays = motion.x, wave = motion.y, pulse = motion.w;
	const float t = weather.aurora_time * motion.z;

	float3 light = 0;
	const float up = max(V.y, 0.0005);
	const float r2 = PLANET_RADIUS * PLANET_RADIUS * up * up;
	const float dh = (LAYER_TOP - LAYER_BOTTOM) / STEPS;
	[loop]
	for (uint i = 0; i < STEPS; ++i)
	{
		// One slice of the layer in height: where the view passes it and how long its way through the slice is
		const float h = LAYER_BOTTOM + (i + 0.5) * dh;
		const float root = sqrt(r2 + 2 * PLANET_RADIUS * h + h * h);
		const float distance = root - PLANET_RADIUS * up;
		const float way = dh * (PLANET_RADIUS + h) / root;
		const float2 p = V.xz * distance; // km east and north of the player

		// How much light the gases give here, by the height above the lower edge
		const float above = h - height.x;
		const float glow = smoothstep(-6, 3, above) * exp(-max(above, 0) / height.y);
		[branch]
		if (glow < 0.002)
			continue;

		// The curtains: wavy lines along the east-west direction around the oval, the main one and two weaker ones
		const float wander = noise_gradient_3D(float3(p.x / 170, t * 0.03, 0.5));
		float curtains = 0;
		[unroll]
		for (uint k = 0; k < 3; ++k)
		{
			const float offset = k == 0 ? 0 : k == 1 ? spacing : -0.65 * spacing;
			const float strength = k == 0 ? 1 : k == 1 ? 0.6 : 0.4;
			const float line_z = oval + offset + wave * (0.6 * sin(p.x / 430 + t * 0.05 + k * 1.7) +
				0.4 * (k == 2 ? -wander : wander));
			const float d = (p.y - line_z) / width;
			curtains += strength * exp(-d * d);
		}
		// Most of the way runs between the curtains: no need for their rays there
		[branch]
		if (curtains < 0.004)
			continue;
		// Rays up the curtains, and the light wandering along them in patches
		const float ray = saturate(0.5 + 0.5 * noise_gradient_3D(float3(p.x / 9 + p.y / 30, t * 0.25, 1.5)));
		const float patches = saturate(0.6 + 0.6 * noise_gradient_3D(float3(p.x / 280, p.y / 280, t * 0.02 + 7.1)));
		float density = curtains * lerp(1, ray * ray * 2.4, rays) * patches;
		// The pulses of a strong aurora run down the curtains
		density *= 1 + pulse * sin(t * 1.6 + h * 0.035 + p.x / 90);

		const float3 color = lerp(lerp(low, mid, saturate(above / 14)), top, saturate((above - 50) / 130));
		light += color * (density * glow * way);
	}
	// The air near the horizon swallows some of it
	light *= shape.x / 60.0 * exp(-0.035 / up);
	output[texel] = light;
}
