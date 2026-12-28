#ifndef VS_VOXEL_SHADOW_HF
#define VS_VOXEL_SHADOW_HF
#include "globals.hlsli"

// VoxelSandbox: the blocks hold back the light of point lights. The blocks that do are bits in a 256^3 grid of half metres
//	around the camera (ChunkRenderer::UpdateVoxelShadow), packed into 4x2x4 32-bit bricks in chunk-first order (8x8x8 chunks,
//	1024 words each). A ray goes through it with a 3D DDA; an empty brick of 2x1x2 m is skipped with a single load.

// So deep (blocks) a ray has to go through solid blocks until nothing is left of the light; less gives a soft edge:
static const float VOXEL_SHADOW_DEPTH = 0.45;
// From so far on (blocks from the light) its map draws the edges of the shadows, a texel is a quarter of a block there:
static const float VOXEL_SHADOW_MAP_EDGES = 16;

// Whether a block (local coordinates) holds back light
inline bool voxel_shadow_solid(in int3 block)
{
	const int4 box = GetWeather().voxel_shadow_box;
	if (!all(uint3(block - box.xyz) < 256u))
		return false;
	const uint3 w = uint3(block + GetWeather().voxel_shadow_origin.xyz) & 255u;
	const uint chunk_slot = (w.x >> 5u) | ((w.z >> 5u) << 3u) | ((w.y >> 5u) << 6u);
	const uint brick = ((w.x >> 2u) & 7u) | (((w.z >> 2u) & 7u) << 3u) | (((w.y >> 1u) & 15u) << 6u);
	const uint word = bindless_buffers[descriptor_index(box.w)].Load(((chunk_slot << 10u) | brick) << 2u);
	return (word >> ((w.x & 3u) | ((w.z & 3u) << 2u) | ((w.y & 1u) << 4u))) & 1u;
}

// Goes from V0 to V1 (in blocks). Returns how far it went through solid blocks, at most VOXEL_SHADOW_DEPTH. Two solid blocks
//	that meet at an edge the ray goes through (a roof on a wall) hold all light.
//	unblocked: so near the light solid blocks do not count (a fire in its furnace)
//	to_surface: the block in which V1 lies does not count, it is the surface itself
//	clear_until, dark_from: how far the ray came before the first solid block, and where all its light was gone (blocks)
inline float voxel_shadow_trace(in float3 V0, in float3 V1, in float unblocked, in bool to_surface, out float clear_until, out float dark_from)
{
	clear_until = 1e6;
	dark_from = 1e6;
	bool arrived = false;
	const float3 dV = V1 - V0;
	const float len = length(dV);
	if (len <= 0.5)
		return 0.0;

	int3 cell = int3(floor(V0));
	const int3 start_cell = cell;
	const int3 end_cell = to_surface ? int3(floor(V1)) : int3(0x7fffffff, 0x7fffffff, 0x7fffffff);
	if (all(cell == end_cell))
		return 0.0;

	const int4 box = GetWeather().voxel_shadow_box;
	ByteAddressBuffer voxel_buf = bindless_buffers[descriptor_index(box.w)];
	const int3 box_min = box.xyz;
	const int3 origin_mod = GetWeather().voxel_shadow_origin.xyz;

	const float3 dir = dV / len;
	const int3 step_dir = int3(dir.x >= 0.0 ? 1 : -1, dir.y >= 0.0 ? 1 : -1, dir.z >= 0.0 ? 1 : -1);
	const float3 abs_dir = max(abs(dir), 1e-5);
	const float3 t_delta = 1.0 / abs_dir;
	float3 t_max = float3(
		(dir.x >= 0.0 ? (float(cell.x + 1) - V0.x) : (V0.x - float(cell.x))) * t_delta.x,
		(dir.y >= 0.0 ? (float(cell.y + 1) - V0.y) : (V0.y - float(cell.y))) * t_delta.y,
		(dir.z >= 0.0 ? (float(cell.z + 1) - V0.z) : (V0.z - float(cell.z))) * t_delta.z
	);

	float t_curr = 0.0;
	float blocked = 0.0;
	int last_axis = -1;

	[loop]
	for (uint iter = 0; iter < 96u && t_curr < len; ++iter)
	{
		const uint3 rel = uint3(cell - box_min);
		if (!all(rel < 256u))
		{
			const float t_next = min(min(t_max.x, t_max.y), t_max.z);
			if (t_max.x <= t_next) { cell.x += step_dir.x; t_max.x += t_delta.x; last_axis = 0; }
			else if (t_max.y <= t_next) { cell.y += step_dir.y; t_max.y += t_delta.y; last_axis = 1; }
			else { cell.z += step_dir.z; t_max.z += t_delta.z; last_axis = 2; }
			t_curr = t_next;
			continue;
		}

		const uint3 w = uint3(cell + origin_mod) & 255u;
		const uint chunk_slot = (w.x >> 5u) | ((w.z >> 5u) << 3u) | ((w.y >> 5u) << 6u);
		const uint brick_in_chunk = ((w.x >> 2u) & 7u) | (((w.z >> 2u) & 7u) << 3u) | (((w.y >> 1u) & 15u) << 6u);
		const uint word = voxel_buf.Load(((chunk_slot << 10u) | brick_in_chunk) << 2u);

		if (word == 0u)
		{
			const uint extra_x = step_dir.x > 0 ? (3u - (w.x & 3u)) : (w.x & 3u);
			const uint extra_y = step_dir.y > 0 ? (1u - (w.y & 1u)) : (w.y & 1u);
			const uint extra_z = step_dir.z > 0 ? (3u - (w.z & 3u)) : (w.z & 3u);
			const float t_bx = t_max.x + float(extra_x) * t_delta.x;
			const float t_by = t_max.y + float(extra_y) * t_delta.y;
			const float t_bz = t_max.z + float(extra_z) * t_delta.z;
			const float t_exit = min(min(t_bx, t_by), t_bz);
			if (t_exit >= len)
			{
				arrived = true;
				break;
			}
			last_axis = (t_bx <= t_exit) ? 0 : ((t_by <= t_exit) ? 1 : 2);
			[unroll] for (uint kx = 0; kx < 4u; ++kx) { if (t_max.x <= t_exit) { cell.x += step_dir.x; t_max.x += t_delta.x; } }
			[unroll] for (uint ky = 0; ky < 2u; ++ky) { if (t_max.y <= t_exit) { cell.y += step_dir.y; t_max.y += t_delta.y; } }
			[unroll] for (uint kz = 0; kz < 4u; ++kz) { if (t_max.z <= t_exit) { cell.z += step_dir.z; t_max.z += t_delta.z; } }
			t_curr = t_exit;
			continue;
		}

		const int3 brick_base = (cell + origin_mod) & ~int3(3, 1, 3);
		[loop]
		for (uint sub = 0; sub < 10u && t_curr < len; ++sub)
		{
			const int3 local = (cell + origin_mod) - brick_base;
			if (any(uint3(local) >= uint3(4u, 2u, 4u)))
				break;

			const float t_next = min(min(t_max.x, t_max.y), t_max.z);
			const int next_axis = (t_max.x <= t_next) ? 0 : ((t_max.y <= t_next) ? 1 : 2);
			const float seg_end = min(t_next, len);

			if (!all(cell == start_cell) && !all(cell == end_cell))
			{
				const uint bit = uint(local.x) | (uint(local.z) << 2u) | (uint(local.y) << 4u);
				if (((word >> bit) & 1u) && seg_end > unblocked)
				{
					const float from = max(t_curr, unblocked);
					clear_until = min(clear_until, from);
					const float missing = VOXEL_SHADOW_DEPTH - blocked;
					blocked += seg_end - from;
					if (blocked >= VOXEL_SHADOW_DEPTH)
					{
						dark_from = from + missing;
						return VOXEL_SHADOW_DEPTH;
					}
					if (last_axis >= 0 && last_axis != next_axis && t_next < len)
					{
						int3 partner = cell;
						if (last_axis == 0) partner.x -= step_dir.x;
						else if (last_axis == 1) partner.y -= step_dir.y;
						else partner.z -= step_dir.z;
						if (next_axis == 0) partner.x += step_dir.x;
						else if (next_axis == 1) partner.y += step_dir.y;
						else partner.z += step_dir.z;
						if (!all(partner == start_cell) && !all(partner == end_cell) && all(uint3(partner - box_min) < 256u))
						{
							if (voxel_shadow_solid(partner))
							{
								dark_from = t_next;
								return VOXEL_SHADOW_DEPTH;
							}
						}
					}
				}
			}

			if (next_axis == 0) { cell.x += step_dir.x; t_max.x += t_delta.x; }
			else if (next_axis == 1) { cell.y += step_dir.y; t_max.y += t_delta.y; }
			else { cell.z += step_dir.z; t_max.z += t_delta.z; }
			last_axis = next_axis;
			t_curr = t_next;
		}
	}

	// (the loop gave up before the end: nothing is known about what is behind)
	if (t_curr < len && !arrived)
		clear_until = min(clear_until, t_curr);
	return blocked;
}

// The map of a light: a tile of the atlas, the directions on an octahedron, with one texel around it that repeats the
//	neighbouring side, so that every direction lies between four texels. at: in texels of the tile
inline float2 voxel_shadow_encode(in float3 dir)
{
	float2 e = dir.xy / (abs(dir.x) + abs(dir.y) + abs(dir.z));
	if (dir.z < 0)
		e = (1.0 - abs(e.yx)) * float2(e.x >= 0 ? 1 : -1, e.y >= 0 ? 1 : -1);
	return (e * 0.5 + 0.5) * float(VOXEL_SHADOW_MAP_SIZE - 2) + 1.0;
}
inline float3 voxel_shadow_decode(in float2 at)
{
	float2 e = (at - 1.0) / float(VOXEL_SHADOW_MAP_SIZE - 2) * 2.0 - 1.0;
	if (abs(e.x) > 1.0) e = float2((e.x > 0 ? 2.0 : -2.0) - e.x, -e.y);
	if (abs(e.y) > 1.0) e = float2(-e.x, (e.y > 0 ? 2.0 : -2.0) - e.y);
	float3 dir = float3(e, 1.0 - abs(e.x) - abs(e.y));
	if (dir.z < 0)
		dir.xy = (1.0 - abs(dir.yx)) * float2(dir.x >= 0 ? 1 : -1, dir.y >= 0 ? 1 : -1);
	return normalize(dir);
}

#endif // VS_VOXEL_SHADOW_HF
