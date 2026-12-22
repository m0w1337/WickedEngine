#include "globals.hlsli"
#include "emittedparticleHF.hlsli"
#include "emittedparticleCubeHF.hlsli"
#include "fogHF.hlsli"

// Particles as cubes along the axes of the world, a strip of 14 vertices each. They grow when they appear.
//	Smoke goes on growing and thins out until nothing is left of it, a glowing cube burns down and shrinks away.
//	The color of a particle is not a color but its light, known by the application: r: the share of the sky and the sun
//	that reaches it, g: the light of fires and glowing blocks (WeatherComponent::block_light_color), which it loses with its
//	age, b: how bright it is itself. With an emissive material it glows instead and cools down.

StructuredBuffer<Particle> particleBuffer : register(t1);
StructuredBuffer<uint> culledIndirectionBuffer : register(t2);
StructuredBuffer<uint> culledIndirectionBuffer2 : register(t3);

static const float HALF_EDGE = 0.58; // of the size of the particle, its corners stay inside the sphere it is culled with

CubeVertexToPixel main(uint vid : SV_VertexID, uint instanceID : SV_InstanceID)
{
	const uint particleIndex = culledIndirectionBuffer2[culledIndirectionBuffer[instanceID]];
	const Particle particle = particleBuffer[particleIndex];
	const float age = saturate(1 - particle.life / particle.maxLife);
	const ShaderMaterial material = EmitterGetMaterial();
	const half3 emissive = material.GetEmissive();
	const bool glows = any(emissive);
	const float size = lerp(particle.sizeBeginEnd.x, particle.sizeBeginEnd.y, age) * smoothstep(0, 0.1, age) * (glows ? 1 - smoothstep(0.55, 1, age) : 1);

	const uint bit = 1u << vid;
	const float3 local = float3((0x287a & bit) != 0, (0x02af & bit) != 0, (0x31e3 & bit) != 0) * 2 - 1;
	const float3 position = particle.position + local * size * HALF_EDGE;

	CubeVertexToPixel Out;
	Out.pos = float4(position, 1);
	Out.clip = dot(Out.pos, GetCamera().clip_plane);
	Out.pos = mul(GetCamera().view_projection, Out.pos);
	Out.local = local;

	const half4 light = unpack_rgba(particle.color);
	const float3 to_particle = particle.position - GetCamera().position;
	const float distance = length(to_particle);

	// (nothing right in front of the eyes)
	Out.color.a = light.a * saturate((distance - 0.35) / 0.5) * (glows ? 1 : 1 - smoothstep(0.35, 1, age));
	Out.fog = GetFog(distance, GetCamera().position, to_particle / max(distance, 0.001));

	[branch]
	if (glows)
	{
		const half heat = 1 - age;
		Out.color.rgb = emissive * half3(heat, heat * heat, heat * heat * heat);
		Out.sun = 0;
		Out.shaded = 0.8;
	}
	else
	{
		half3 ambient = GetAmbientColor();
		[branch]
		if (GetScene().globalprobe >= 0)
		{
			TextureCube<half4> cubemap = bindless_cubemaps_half4[descriptor_index(GetScene().globalprobe)];
			uint2 dim;
			uint mipcount;
			cubemap.GetDimensions(0, dim.x, dim.y, mipcount);
			ambient += cubemap.SampleLevel(sampler_linear_clamp, float3(0, 1, 0), mipcount).rgb;
		}
		// Each a little lighter or darker than the next:
		const half3 albedo = half3(1, 0.97, 0.94) * light.b * (0.88 + 0.24 * frac(particleIndex * 0.618034));
		const half warm = light.g * (1 - age);
		Out.color.rgb = albedo * (ambient * light.r + (half3)GetWeather().block_light_color.rgb * warm);
		Out.sun = albedo * GetSunColor() * light.r / PI;
		Out.shaded = 1;
	}
	return Out;
}
