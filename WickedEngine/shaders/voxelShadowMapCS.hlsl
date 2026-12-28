#include "globals.hlsli"
#include "voxelShadowHF.hlsli"

// VoxelSandbox: how far the light of a point light comes in each direction, see shadow_voxel_point.
//	x: up to where nothing is in its way, y: from where on it is dark (blocks / VOXEL_SHADOW_MAP_REACH, 1: never)
PUSHCONSTANT(push, VoxelShadowMapPush);

RWTexture2D<unorm float2> output : register(u0);

[numthreads(8, 8, 1)]
void main(uint3 DTid : SV_DispatchThreadID)
{
	const float3 from = push.position * 2.0;
	const float3 dir = voxel_shadow_decode(float2(DTid.xy) + 0.5);
	float clear_until, dark_from;
	voxel_shadow_trace(from, from + dir * (push.range * 2.0 + 1.0), push.unblocked * 2.0, false, clear_until, dark_from);
	output[push.tile + DTid.xy] = saturate(float2(clear_until, dark_from) / VOXEL_SHADOW_MAP_REACH);
}
