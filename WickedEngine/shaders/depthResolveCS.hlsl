#include "globals.hlsli"
#include "ShaderInterop_Renderer.h"

// Makes the depth texture that the shaders read (with its mip chain) from the depth buffer of the main camera, when nothing
//	needs the primitiveIDs that visibility_resolveCS makes it from. Of a multisampled pixel the first sample is taken, like the
//	primitiveID there. The mips hold the farthest depth of their pixels (reversed Z, 0 is the sky).

#ifdef DEPTH_MSAA
Texture2DMS<float> input_depth : register(t0);
#else
Texture2D<float> input_depth : register(t0);
#endif // DEPTH_MSAA

RWTexture2D<float> output_depth_mip0 : register(u0);
RWTexture2D<float> output_depth_mip1 : register(u1);
RWTexture2D<float> output_depth_mip2 : register(u2);
RWTexture2D<float> output_depth_mip3 : register(u3);
RWTexture2D<float> output_depth_mip4 : register(u4);

struct DepthResolvePush
{
	uint2 resolution;
	float foreground_depth_range; // the part of the depth range nearest to the camera that foreground objects are squeezed into, 0: none
	float padding;
};
PUSHCONSTANT(push, DepthResolvePush);

groupshared float shared_depth[8][8];

[numthreads(16 * 16, 1, 1)]
void main(uint3 Gid : SV_GroupID, uint groupIndex : SV_GroupIndex)
{
	const uint2 GTid = remap_lane_quads(groupIndex);
	const uint2 pixel = Gid.xy * 16 + GTid;

	float depth = 0;
	if (all(pixel < push.resolution))
	{
#ifdef DEPTH_MSAA
		depth = input_depth.Load(pixel, 0);
#else
		depth = input_depth[pixel];
#endif // DEPTH_MSAA
		const float foreground_begin = 1 - push.foreground_depth_range;
		if (push.foreground_depth_range > 0 && depth > foreground_begin)
		{
			depth = (depth - foreground_begin) / push.foreground_depth_range; // back to the true depth
		}
	}

	output_depth_mip0[pixel] = depth;

	const float min_x = min(depth, QuadReadAcrossX(depth));
	const float min_mip1 = min(min_x, QuadReadAcrossY(min_x));
	if ((GTid.x & 1) == 0 && (GTid.y & 1) == 0)
	{
		output_depth_mip1[pixel / 2] = min_mip1;
		shared_depth[GTid.y / 2][GTid.x / 2] = min_mip1;
	}
	GroupMemoryBarrierWithGroupSync();

	if ((GTid.x & 3) == 0 && (GTid.y & 3) == 0)
	{
		const uint2 at = GTid / 2;
		const float min_mip2 = min(min(shared_depth[at.y][at.x], shared_depth[at.y][at.x + 1]), min(shared_depth[at.y + 1][at.x], shared_depth[at.y + 1][at.x + 1]));
		shared_depth[at.y][at.x] = min_mip2;
		output_depth_mip2[pixel / 4] = min_mip2;
	}
	GroupMemoryBarrierWithGroupSync();

	if ((GTid.x & 7) == 0 && (GTid.y & 7) == 0)
	{
		const uint2 at = GTid / 2;
		const float min_mip3 = min(min(shared_depth[at.y][at.x], shared_depth[at.y][at.x + 2]), min(shared_depth[at.y + 2][at.x], shared_depth[at.y + 2][at.x + 2]));
		shared_depth[at.y][at.x] = min_mip3;
		output_depth_mip3[pixel / 8] = min_mip3;
	}
	GroupMemoryBarrierWithGroupSync();

	if (groupIndex == 0)
	{
		output_depth_mip4[pixel / 16] = min(min(shared_depth[0][0], shared_depth[0][4]), min(shared_depth[4][0], shared_depth[4][4]));
	}
}
