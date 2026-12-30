#ifndef WI_OBJECTSHADER_HF
#define WI_OBJECTSHADER_HF

#ifdef TRANSPARENT
#else
#define SHADOW_MASK_ENABLED
#endif // TRANSPARENT

#if !defined(TRANSPARENT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)
#define DISABLE_ALPHATEST
#endif // !defined(TRANSPARENT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)

#ifdef PLANARREFLECTION
#define DISABLE_ENVMAPS
#define DISABLE_VOXELGI
#endif // PLANARREFLECTION

#ifdef WATER
#define DISABLE_ENVMAPS
#define DISABLE_VOXELGI
#endif // WATER

//#define LIGHTMAP_QUALITY_BICUBIC

#ifdef DISABLE_ALPHATEST
#define EARLY_DEPTH_STENCIL
#endif // DISABLE_ALPHATEST

#ifdef EARLY_DEPTH_STENCIL
#define SVT_FEEDBACK
#endif // EARLY_DEPTH_STENCIL

#ifdef TERRAINBLENDED
#define TEXTURE_SLOT_NONUNIFORM
#endif // TERRAINBLENDED

#if !defined(OBJECTSHADER_LAYOUT_COMMON) && !defined(ENVMAPRENDERING)
#define DISABLE_SVT
#endif // !defined(OBJECTSHADER_LAYOUT_COMMON) && !defined(ENVMAPRENDERING)

#include "globals.hlsli"
#include "brdf.hlsli"
#include "lightingHF.hlsli"
#include "skyAtmosphere.hlsli"
#include "fogHF.hlsli"
#include "ShaderInterop_SurfelGI.h"
#include "ShaderInterop_DDGI.h"
#include "shadingHF.hlsli"

// DEFINITIONS
//////////////////

PUSHCONSTANT(push, ObjectPushConstants);

#define GetMesh() (load_geometry(push.geometryIndex))
#define GetMaterial() (load_material(push.materialIndex))

//#define sampler_objectshader bindless_samplers[descriptor_index(GetMaterial().sampler_descriptor)]
#define sampler_objectshader bindless_samplers[descriptor_index(push.samplerIndex)] // This one loads it faster from push constant than the above that loads from material struct but it must be fed per draw call

// Use these to compile this file as shader prototype:
//#define OBJECTSHADER_COMPILE_VS				- compile vertex shader prototype
//#define OBJECTSHADER_COMPILE_PS				- compile pixel shader prototype

// Use these to define the expected layout for the shader:
//#define OBJECTSHADER_LAYOUT_SHADOW			- layout for shadow pass
//#define OBJECTSHADER_LAYOUT_SHADOW_TEX		- layout for shadow pass and alpha test or transparency
//#define OBJECTSHADER_LAYOUT_PREPASS			- layout for prepass
//#define OBJECTSHADER_LAYOUT_PREPASS_TEX		- layout for prepass and alpha test or dithering
//#define OBJECTSHADER_LAYOUT_COMMON			- layout for common passes

// Use these to enable features for the shader:
//	(Some of these are enabled automatically with OBJECTSHADER_LAYOUT defines)
//#define OBJECTSHADER_USE_CLIPPLANE				- shader will be clipped according to camera clip planes
//#define OBJECTSHADER_USE_COLOR					- shader will use colors (material color, vertex color...)
//#define OBJECTSHADER_USE_DITHERING				- shader will use dithered transparency
//#define OBJECTSHADER_USE_UVSETS					- shader will sample textures with uv sets
//#define OBJECTSHADER_USE_NORMAL					- shader will use normals
//#define OBJECTSHADER_USE_TANGENT					- shader will use tangents, normal mapping
//#define OBJECTSHADER_USE_EMISSIVE					- shader will use emissive
//#define OBJECTSHADER_USE_RENDERTARGETARRAYINDEX	- shader will use dynamic render target slice selection
//#define OBJECTSHADER_USE_VIEWPORTARRAYINDEX		- shader will use dynamic viewport selection
//#define OBJECTSHADER_USE_NOCAMERA					- shader will not use camera space transform
//#define OBJECTSHADER_USE_INSTANCEINDEX			- shader will use instance ID
//#define OBJECTSHADER_USE_CAMERAINDEX				- shader will use camera ID
//#define OBJECTSHADER_USE_COMMON					- shader will use atlas, ambient occlusion, wetmap
//#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER	- shader will load vertex ID through provoking index buffer reordering


#ifdef OBJECTSHADER_LAYOUT_SHADOW
#define OBJECTSHADER_USE_CAMERAINDEX
#endif // OBJECTSHADER_LAYOUT_SHADOW

#ifdef OBJECTSHADER_LAYOUT_SHADOW_TEX
#define OBJECTSHADER_USE_INSTANCEINDEX
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_CAMERAINDEX
#endif // OBJECTSHADER_LAYOUT_SHADOW_TEX

#ifdef OBJECTSHADER_LAYOUT_PREPASS
#define PREPASS
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_INSTANCEINDEX
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_SHADOW

#ifdef OBJECTSHADER_LAYOUT_PREPASS_TEX
#define PREPASS
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_DITHERING
#define OBJECTSHADER_USE_INSTANCEINDEX
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_SHADOW_TEX

#ifdef OBJECTSHADER_LAYOUT_COMMON
#define OBJECTSHADER_USE_CLIPPLANE
#define OBJECTSHADER_USE_UVSETS
#define OBJECTSHADER_USE_COLOR
#define OBJECTSHADER_USE_NORMAL
#define OBJECTSHADER_USE_TANGENT
#define OBJECTSHADER_USE_EMISSIVE
#define OBJECTSHADER_USE_INSTANCEINDEX
#define OBJECTSHADER_USE_COMMON
#ifndef OBJECTSHADER_COMPILE_MS
#define OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER // even though primitiveID is not exported, color pass required to have same primitive order on Intel GPU, otherwise depth mismatch occurs
#endif // OBJECTSHADER_COMPILE_MS
#endif // OBJECTSHADER_LAYOUT_COMMON

struct VertexInput
{
	uint vertexID : SV_VertexID;
	uint instanceID : SV_InstanceID;
	STEREO_VIEWID_FIELD
	
#ifdef OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
	uint GetPrimitiveID()
	{
		// For prepass the meshopt_generateProvokingIndexBuffer is used to emulate SV_PrimitiveID via provoking vertex
		PrimitiveID prim;
		prim.init();
		prim.primitiveIndex = vertexID - GetMesh().indexOffset / 3;
		prim.instanceIndex = GetInstancePointer().GetInstanceIndex();
		prim.subsetIndex = push.geometryIndex - GetInstance().geometryOffset;
		return prim.pack(GetInstance(), GetMesh());
	}
#endif // OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER

	uint GetVertexID()
	{
#ifdef OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
		// For prepass the meshopt_generateProvokingIndexBuffer is used to emulate SV_PrimitiveID via provoking vertex
		return bindless_buffers_uint[descriptor_index(GetMesh().ib_reorder)][vertexID];
#else
		return vertexID;
#endif // OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER
	}

	float4 GetPositionWind()
	{
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_pos_wind)][GetVertexID()];
	}

	float4 GetUVSets()
	{
		[branch]
		if (GetMesh().vb_uvs < 0)
			return 0;
		return lerp(GetMesh().uv_range_min.xyxy, GetMesh().uv_range_max.xyxy, bindless_buffers_float4[descriptor_index(GetMesh().vb_uvs)][GetVertexID()]);
	}

	ShaderMeshInstancePointer GetInstancePointer()
	{
		if (push.instances >= 0)
			return bindless_buffers[descriptor_index(push.instances)].Load<ShaderMeshInstancePointer>(push.instance_offset + instanceID * sizeof(ShaderMeshInstancePointer));

		ShaderMeshInstancePointer poi;
		poi.init();
		return poi;
	}

	float2 GetAtlasUV()
	{
		[branch]
		if (GetMesh().vb_atl < 0)
			return 0;
		return bindless_buffers_float2[descriptor_index(GetMesh().vb_atl)][GetVertexID()];
	}

	half4 GetVertexColor()
	{
		[branch]
		if (GetMesh().vb_col < 0)
			return 1;
		return bindless_buffers_half4[descriptor_index(GetMesh().vb_col)][GetVertexID()];
	}
	
	float3 GetNormal()
	{
		[branch]
		if (GetMesh().vb_nor < 0)
			return 0;
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_nor)][GetVertexID()].xyz;
	}

	float4 GetTangent()
	{
		[branch]
		if (GetMesh().vb_tan < 0)
			return 0;
		return bindless_buffers_float4[descriptor_index(GetMesh().vb_tan)][GetVertexID()];
	}

	ShaderMeshInstance GetInstance()
	{
		if (push.instances >= 0)
			return load_instance(GetInstancePointer().GetInstanceIndex());

		ShaderMeshInstance inst;
		inst.init();
		return inst;
	}

	half GetVertexAO()
	{
		[branch]
		if (GetInstance().vb_ao < 0)
			return 1;
		return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_ao))][GetVertexID()];
	}

	half GetWetmap()
	{
		//[branch]
		//if (GetInstance().vb_wetmap < 0)
		//	return 0;
		//return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_wetmap))][GetVertexID()];

		// There is something seriously bad with AMD driver's shader compiler as the above commented version works incorrectly and this works correctly but only for wetmap
		[branch]
		if (GetInstance().vb_wetmap >= 0)
			return bindless_buffers_half[NonUniformResourceIndex(descriptor_index(GetInstance().vb_wetmap))][GetVertexID()];
		return 0;
	}
};


// The depth of the snow in meters (WeatherComponent::snow_depth) at a height, from the climate of a vertex. Without noise: the
//	depth prepass and the color pass must get exactly the same. GetLocalSnowDepth() of the game does the same.
inline float SnowDepth(float height, float climate)
{
	const float above = height - (GetWeather().snow_line + climate * GetWeather().snow_line_range);
	return min(0.5, max(GetWeather().snow_depth * smoothstep(-6.0, 6.0, above), 0.5 * smoothstep(20.0, 70.0, above)));
}
// Lifts a vertex of the snow mesh (kind 3 in the atlas uv, the x is its part of the depth). It goes down into the ground at
//	a distance, where the coarse chunks have no snow mesh. Without depth it lies below the ground.
inline float SnowLift(float3 world_position, float2 atlas)
{
	const uint code = (uint)round(saturate(atlas.y) * 65535.0);
	if (GetWeather().snow_line_range <= 0 || (code >> 13u) != 3u)
		return 0;
	const float fade = saturate((53.0 - distance(world_position, GetCamera().position)) / 14.0);
	const float depth = SnowDepth(world_position.y, (code & 8191u) / 8191.0) * fade;
	// Without depth it lies below the chamfer of the block edges, with some snow only a little below their tops:
	return depth * atlas.x - lerp(0.15, 0.012, saturate(depth / 0.04));
}

// Ice on water (the liquids have the code of the climate like the snow, the x is the sky above them, 0 on their sides and on
//	lava): its amount from 0 to 1 at a height, ICE_BEGIN and ICE_FULL of the game. Linear, so that the edges of quads of
//	different sizes stay together.
inline float IceAmount(float height, float2 atlas)
{
	if (GetWeather().snow_line_range <= 0 || atlas.x < 0.01)
		return 0;
	const uint code = (uint)round(saturate(atlas.y) * 65535.0);
	const float above = height - (GetWeather().snow_line + (code & 8191u) / 8191.0 * GetWeather().snow_line_range);
	return saturate((above - 2.0) / 3.0);
}

struct VertexSurface
{
	float4 position;
	float4 uvsets;
	float2 atlas;
	half4 color;
	float3 normal;
	float4 tangent;
	half ao;
	half wet;
	half block_light;
	half ore_edge;
	half3 sky_tint; // the color that the light of the sky has here, behind stained glass and ice
	uint fringe; // see SurfaceFringe

	inline void create(in ShaderMaterial material, in VertexInput input)
	{
		ShaderMeshInstance inst = input.GetInstance();
		float4 pos_wind = input.GetPositionWind();
		position = float4(pos_wind.xyz, 1);
		ore_edge = half(pos_wind.w);
		fringe = 0;
#ifdef OBJECTSHADER_USE_COMMON
		[branch]
		if (material.fringe_table >= 0 && inst.vb_ao >= 0)
		{
			// (a buffer without the marks gives 0 for z)
			const float2 marks = bindless_buffers_float4[NonUniformResourceIndex(descriptor_index(inst.vb_ao))][input.GetVertexID()].zw;
			const uint low = (uint)round(marks.x * 65535.0);
			fringe = low == 0 ? 0 : (low | ((uint)round(marks.y * 65535.0) << 16u));
		}
#endif // OBJECTSHADER_USE_COMMON
		color = half4(material.GetBaseColor() * inst.GetColor());

		block_light = 0;
		[branch]
		if (material.IsUsingVertexColors() || material.IsBlockLight())
		{
			half4 vertex_color = input.GetVertexColor();
			[branch]
			if (material.IsBlockLight())
			{
				// The alpha is the light level of the vertex (MaterialComponent::SetBlockLight()):
				block_light = vertex_color.a;
				vertex_color.a = 1;
			}
			[branch]
			if (material.IsUsingVertexColors())
			{
				color *= vertex_color;
			}
		}

		[branch]
		if (!material.IsTransparent())
		{
			color.a = 1;
		}

		color.a *= half(1 - input.GetInstancePointer().GetDither());

		[branch]
		if (material.IsUsingVertexAO())
		{
			ao = input.GetVertexAO();
		}
		else
		{
			ao = 1;
		}
		sky_tint = 1;
		[branch]
		if (inst.local_light & LOCAL_LIGHT_VALID)
		{
			// An object in the light of the blocks around it:
			ao = half((inst.local_light & 0xFFu) / 255.0);
			block_light = max(block_light, half(((inst.local_light >> 8u) & 0xFFu) / 255.0));
			sky_tint = half3(uint3(inst.local_tint, inst.local_tint >> 8u, inst.local_tint >> 16u) & 0xFFu) / 255.0h;
		}
#ifdef OBJECTSHADER_USE_COMMON
		else if (inst.vb_tint >= 0)
		{
			sky_tint = bindless_buffers_half4[NonUniformResourceIndex(descriptor_index(inst.vb_tint))][input.GetVertexID()].rgb;
		}
#endif // OBJECTSHADER_USE_COMMON

		float3x3 adjoint = inst.transformRaw.GetMatrixAdjoint();
		normal = input.GetNormal();
		normal = mul(adjoint, normal);
		normal = any(normal) ? normalize(normal) : 0;

		tangent = input.GetTangent();
		tangent.xyz = mul(adjoint, tangent.xyz);
		tangent.xyz = any(tangent.xyz) ? normalize(tangent.xyz) : 0;
		
		uvsets = input.GetUVSets();
		uvsets.xy = mad(uvsets.xy, material.texMulAdd.xy, material.texMulAdd.zw);

		atlas = input.GetAtlasUV();

		position = mul(inst.transform.GetMatrix(), position);

		[branch]
		if (material.IsRainWetness())
		{
			position.y += SnowLift(position.xyz, atlas);
		}
		else if (material.IsVertexFlow())
		{
			// The ice reaches up to the top of the block of water, an eighth of it:
			position.y += IceAmount(position.y, atlas) * 0.0625;
		}

		wet = input.GetWetmap();

#ifndef DISABLE_WIND
		// VoxelSandbox: the trees in a storm (tree_bend())
		float3 bent = 0;
		[branch]
		if (tree_bend_active() && inst.vb_ao >= 0)
		{
			bent = tree_bend(position.xyz, bindless_buffers_float2[NonUniformResourceIndex(descriptor_index(inst.vb_ao))][input.GetVertexID()].g, false);
		}
		[branch]
		if (material.IsBladeBend())
		{
			// VoxelSandbox: turned about the root of the tuft (blade_bend()), the root in the second uv set:
			const float3 root = mul(inst.transformRaw.GetMatrix(), float4(uvsets.z, 0, uvsets.w, 1)).xyz;
			BladeBend bend = blade_bend(root, false);
			position.xyz = bend.turn_point(position.xyz, pos_wind.w);
			normal = bend.turn(normal, pos_wind.w);
			tangent.xyz = bend.turn(tangent.xyz, pos_wind.w);
			position.xyz += sample_wind(position.xyz, BLADE_FLUTTER * pos_wind.w * pos_wind.w);
		}
		else if (material.IsUsingWind())
		{
			position.xyz += sample_wind(position.xyz, pos_wind.w);
		}
		position.xyz += bent;
#endif // DISABLE_WIND

		// VoxelSandbox: the blocky meadow hands over between its plants and its cards (blocky_card_hidden()):
		[branch]
		if (material.userdata.y == BLOCKY_CARD_MARK && material.userdata.w != 0 && !material.IsOreOverlay())
		{
			const float3 root = material.IsBladeBend() ? mul(inst.transformRaw.GetMatrix(), float4(0, 0, 0, 1)).xyz :
				mul(inst.transformRaw.GetMatrix(), float4(uvsets.z * BLOCKY_CARD_ROOT_SCALE, 0, uvsets.w * BLOCKY_CARD_ROOT_SCALE, 1)).xyz;
			if (blocky_card_hidden(material.userdata, root))
			{
				position.xyz = root;
			}
		}
	}
};

struct PixelInput
{
	precise float4 pos : SV_Position;

#ifdef OBJECTSHADER_COMPILE_PS
	STEREO_VIEWID_FIELD
#endif // OBJECTSHADER_COMPILE_PS

#ifdef OBJECTSHADER_USE_COLOR
	half4 color : COLOR;
#endif // OBJECTSHADER_USE_COLOR
	
#ifndef OBJECTSHADER_COMPILE_MS // Per-primitive params are handled separately by mesh shader
#if defined(OBJECTSHADER_USE_INSTANCEINDEX) || defined(OBJECTSHADER_USE_DITHERING) || defined(OBJECTSHADER_USE_CAMERAINDEX)
	uint poi : INSTANCEPOINTER;
#endif // OBJECTSHADER_USE_INSTANCEINDEX || OBJECTSHADER_USE_DITHERING || OBJECTSHADER_USE_CAMERAINDEX

#if defined(PREPASS)
	uint primitiveID : PRIMITIVEID;
#endif // defined(PREPASS)
#endif // OBJECTSHADER_COMPILE_MS

#ifdef OBJECTSHADER_USE_COMMON
	float2 atl : ATLAS;
	half4 ao_wet : COMMON; // z: the block light (SetBlockLight()), w: ore deposit boundary code
	half3 sky_tint : SKYTINT;
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_UVSETS
	float4 uvsets : UVSETS;
#endif // OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_TANGENT
	float4 tan : TANGENT;
#endif // OBJECTSHADER_USE_TANGENT

// Reminder: NORMAL is used by all tessellation shaders for PN-triangle smoothing, but it will be stripped from pixel shader in prepass, so anything that will be needed in
//	both tessellation and pixel shaders can not be put after NORMAL!
#ifdef OBJECTSHADER_USE_NORMAL
	float3 nor : NORMAL;
#endif // OBJECTSHADER_USE_NORMAL

// (the last one that a pixel shader reads, so that the pixel shaders without it can leave it out)
#if defined(OBJECTSHADER_USE_COMMON) && (!defined(OBJECTSHADER_COMPILE_PS) || defined(SURFACE_FRINGE))
	nointerpolation uint fringe : FRINGE; // see SurfaceFringe
#endif // OBJECTSHADER_USE_COMMON && (!OBJECTSHADER_COMPILE_PS || SURFACE_FRINGE)

// Reminder: SV_ClipDistance0 is not required in pixel shader, so it can be stripped out even though it is still used by rasterizer
#ifndef OBJECTSHADER_COMPILE_PS
#ifdef OBJECTSHADER_USE_CLIPPLANE
	float clip : SV_ClipDistance0;
#endif // OBJECTSHADER_USE_CLIPPLANE
#endif // OBJECTSHADER_COMPILE_PS

#ifndef OBJECTSHADER_COMPILE_MS // Per-primitive params are handled separately by mesh shader
#ifndef OBJECTSHADER_COMPILE_PS
#ifdef OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
	uint RTIndex : SV_RenderTargetArrayIndex;
#endif // OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
#ifdef OBJECTSHADER_USE_VIEWPORTARRAYINDEX
	uint VPIndex : SV_ViewportArrayIndex;
#endif // OBJECTSHADER_USE_VIEWPORTARRAYINDEX
#endif // OBJECTSHADER_COMPILE_PS

#ifdef OBJECTSHADER_USE_INSTANCEINDEX
	inline uint GetInstanceIndex()
	{
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetInstanceIndex();
	}
#endif // OBJECTSHADER_USE_INSTANCEINDEX

#ifdef OBJECTSHADER_USE_DITHERING
	inline half GetDither()
	{
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetDither();
	}
#endif // OBJECTSHADER_USE_DITHERING

	inline uint GetCameraIndex()
	{
#ifdef OBJECTSHADER_USE_CAMERAINDEX
		ShaderMeshInstancePointer pointer;
		pointer.data = poi;
		return pointer.GetCameraIndex();
#else
		return g_xCameraIndex;
#endif // OBJECTSHADER_USE_CAMERAINDEX
	}
	
#ifdef OBJECTSHADER_USE_UVSETS
	inline float4 GetUVSets()
	{
		return uvsets;
	}
#endif // OBJECTSHADER_USE_UVSETS

	inline float3 GetPos3D()
	{
		ShaderCamera camera = GetCameraIndexed(GetCameraIndex());
		return camera.screen_to_world(pos);
	}

	inline float3 GetViewVector()
	{
		ShaderCamera camera = GetCameraIndexed(GetCameraIndex());
		return camera.screen_to_view(pos);
	}

#endif // OBJECTSHADER_COMPILE_MS
};

PixelInput vertex_to_pixel_export(VertexInput input)
{
	STEREO_VIEWID_APPLY(input.stereo_view_id);
	ShaderMaterial material = GetMaterial();

	VertexSurface surface;
	surface.create(material, input);

	PixelInput Out;
	
	Out.pos = surface.position;

#ifdef OBJECTSHADER_USE_CAMERAINDEX
	ShaderCamera camera = GetCameraIndexed(input.GetInstancePointer().GetCameraIndex());
#else
	ShaderCamera camera = GetCamera();
#endif // OBJECTSHADER_USE_CAMERAINDEX

#ifndef OBJECTSHADER_USE_NOCAMERA
	Out.pos = mul(camera.view_projection, Out.pos);
#endif // OBJECTSHADER_USE_NOCAMERA

#ifndef OBJECTSHADER_COMPILE_PS
#ifdef OBJECTSHADER_USE_CLIPPLANE
	Out.clip = dot(surface.position, camera.clip_plane);
#endif // OBJECTSHADER_USE_CLIPPLANE
#endif // OBJECTSHADER_COMPILE_PS

#ifdef OBJECTSHADER_USE_COLOR
	Out.color = surface.color;
#endif // OBJECTSHADER_USE_COLOR

#ifdef OBJECTSHADER_USE_UVSETS
	Out.uvsets = surface.uvsets;
#endif // OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_NORMAL
	Out.nor = surface.normal;
#endif // OBJECTSHADER_USE_NORMAL

#ifdef OBJECTSHADER_USE_COMMON
	Out.atl = surface.atlas;
	Out.sky_tint = surface.sky_tint;
	Out.ao_wet = half4(surface.ao, surface.wet, surface.block_light, surface.ore_edge);
#if !defined(OBJECTSHADER_COMPILE_PS) || defined(SURFACE_FRINGE)
	Out.fringe = surface.fringe;
#endif // !OBJECTSHADER_COMPILE_PS || SURFACE_FRINGE
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_TANGENT
	Out.tan = surface.tangent;
#endif // OBJECTSHADER_USE_TANGENT

// Per-primitive attribute export can go below here (excluded in mesh shaders)

#ifndef OBJECTSHADER_COMPILE_MS

#if defined(OBJECTSHADER_USE_INSTANCEINDEX) || defined(OBJECTSHADER_USE_DITHERING) || defined(OBJECTSHADER_USE_CAMERAINDEX)
	Out.poi = input.GetInstancePointer().data;
#endif // OBJECTSHADER_USE_INSTANCEINDEX || OBJECTSHADER_USE_DITHERING || OBJECTSHADER_USE_CAMERAINDEX
	
#if defined(PREPASS) && defined(OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER)
	Out.primitiveID = input.GetPrimitiveID();
#endif // defined(PREPASS) && defined(OBJECTSHADER_USE_PROVOKING_INDEX_BUFFER)

#if !defined(OBJECTSHADER_COMPILE_PS)
#ifdef OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
	Out.RTIndex = input.GetInstancePointer().GetCameraIndex();
#endif // OBJECTSHADER_USE_RENDERTARGETARRAYINDEX
#ifdef OBJECTSHADER_USE_VIEWPORTARRAYINDEX
	Out.VPIndex = input.GetInstancePointer().GetCameraIndex();
#endif // OBJECTSHADER_USE_VIEWPORTARRAYINDEX
#endif // !defined(OBJECTSHADER_COMPILE_PS)

#endif // OBJECTSHADER_COMPILE_MS

	return Out;
}


// The leaf cards of the tree crowns hold their own coordinates in the second uv set instead of edge distances, -1 to 1
//	from their middle plus this offset (LEAF_CARD_UV in vsChunkMesher.h). Outside of the pixel shader block, the vertex
//	shader of the shadows (shadowVS_alphatest, OBJECTSHADER_SKIP_LEAF_CARDS) uses them too:
static const float LEAF_CARD_OFFSET = 64;
inline bool IsLeafCard(float2 encoded)
{
	return encoded.x > LEAF_CARD_OFFSET * 0.75;
}
// How much of the leaves of a leaf card stay: all in the middle, none at the border. The border is ragged at the size of a
//	few leaves (value noise on the texture), so the card looks like a loose cluster of leaves and not like a square.
//	uv: the texture coordinates of the leaves (about 0.5 per meter)
inline half LeafCardKeep(float2 uv, float2 encoded)
{
	const float distance = length(encoded - LEAF_CARD_OFFSET);
	const float2 cell = uv * 40;
	const float2 i = floor(cell);
	const float2 f = cell - i;
	const float2 s = f * f * (3 - 2 * f);
	const int2 c = int2(i);
	const float n00 = hash1(uint(c.x) * 73856093U ^ uint(c.y) * 19349663U);
	const float n10 = hash1(uint(c.x + 1) * 73856093U ^ uint(c.y) * 19349663U);
	const float n01 = hash1(uint(c.x) * 73856093U ^ uint(c.y + 1) * 19349663U);
	const float n11 = hash1(uint(c.x + 1) * 73856093U ^ uint(c.y + 1) * 19349663U);
	const float noise = lerp(lerp(n00, n10, s.x), lerp(n01, n11, s.x), s.y);
	return (half)saturate((0.92 + 0.36 * (noise - 0.5) - distance) / 0.3);
}

// OBJECT SHADER PROTOTYPE
///////////////////////////

#ifdef OBJECTSHADER_COMPILE_VS

// Vertex shader base:
PixelInput main(VertexInput input)
{
	PixelInput Out = vertex_to_pixel_export(input);
#if defined(OBJECTSHADER_SKIP_LEAF_CARDS) && defined(OBJECTSHADER_USE_UVSETS)
	// The leaf cards cast no shadows (many layers of cutout leaves, expensive in the shadow maps; the leaf blocks cast
	//	the shadow of the crown): all corners of a card go to one place outside the view, its triangles are dropped
	//	before they are drawn.
	[branch]
	if (IsLeafCard(Out.uvsets.zw))
	{
		Out.pos = float4(2, 2, 2, 1);
	}
#endif // OBJECTSHADER_SKIP_LEAF_CARDS && OBJECTSHADER_USE_UVSETS
	return Out;
}

#endif // OBJECTSHADER_COMPILE_VS


#ifdef OBJECTSHADER_COMPILE_PS

// Possible switches:
//	PREPASS				-	assemble object shader for depth prepass rendering
//	DEPTHONLY			-	assemble object shader for depth prepass rendering with no return
//	TRANSPARENT			-	assemble object shader for tiled forward transparent rendering
//	ENVMAPRENDERING		-	modify object shader for envmap rendering
//	PLANARREFLECTION	-	include planar reflection sampling
//	PARALLAXOCCLUSIONMAPPING					-	include parallax occlusion mapping computation
//	WATER				-	include specialized water shader code
//  ... and other material type specific defines

// The second uv set can hold the distances in meters to the edges of a flat surface along the two directions of the face,
//	see MaterialComponent::SetParallaxEdgeFade() and SetEdgeBevel(). Inner edges are marked with an offset:
static const float EDGE_BEVEL_CONCAVE_OFFSET = 32;
inline float2 IsEdgeConcave(float2 encoded)
{
	return step(EDGE_BEVEL_CONCAVE_OFFSET * 0.75, encoded);
}
// VoxelSandbox: the faces of chamfered blocks carry the axis they face too, the same on the whole face: the first distance
//	(0 to 1) is moved down by FACE_AXIS_STEP for x, twice for y, three times for z (StoreVertices in
//	client/vsChunkMeshUpload.cpp). 0: not such a face, else the axis + 1
static const float FACE_AXIS_STEP = 4;
inline int GetFaceAxis(float2 encoded)
{
	return encoded.x < -1 ? (int)round(0.125 - encoded.x / FACE_AXIS_STEP) : 0;
}
inline float2 DecodeEdgeDistance(float2 encoded)
{
	encoded.x += FACE_AXIS_STEP * GetFaceAxis(encoded);
	return encoded - IsEdgeConcave(encoded) * EDGE_BEVEL_CONCAVE_OFFSET;
}

// VoxelSandbox: patterns that lie on the world. Far from the origin a position in meters has too few digits for them: at 10 km
//	it goes in steps of a millimeter, and a hash made of the sine of such numbers repeats itself, the grains of the snow
//	stood there in a regular grid of diamonds. So the patterns take a position that repeats after WORLD_PATTERN_PERIOD and
//	is measured from the camera (GetWorldPatternPosition), and a hash of whole numbers.
static const float WORLD_PATTERN_PERIOD = 4096; // meters, a power of two and whole blocks
// The way from the camera to the surface. Its derivatives are those of the position, without the steps of large numbers
inline float3 GetCameraOffset(ShaderCamera camera, float4 svposition)
{
	const float2 uv = svposition.xy * camera.internal_resolution_rcp;
	return (camera.frustum_corners.screen_to_farplane(uv) - camera.position) * (svposition.w * camera.z_far_rcp);
}
inline float3 GetWorldPatternPosition(float3 camera_position, float3 camera_offset)
{
	const float3 P = camera_position - floor(camera_position / WORLD_PATTERN_PERIOD) * WORLD_PATTERN_PERIOD + camera_offset;
	return P - floor(P / WORLD_PATTERN_PERIOD) * WORLD_PATTERN_PERIOD;
}
// pcg3d, https://www.jcgt.org/published/0009/03/02/
inline uint3 WorldHash(int3 cell)
{
	uint3 v = asuint(cell) * 1664525u + 1013904223u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return v;
}
inline float3 WorldGradient(float3 cell)
{
	return float3(WorldHash(int3(cell)) >> 8u) * (2.0 / 16777215.0) - 1.0;
}
// Gradient noise like noise_gradient_3D(P * scale + offset). It goes on without a seam where the pattern position starts
//	again: a period holds a whole number of cells, for which the scale is rounded a little. offset can grow with the time
float WorldNoise(float3 pattern_P, float3 scale, float3 offset = 0)
{
	const float3 rounded = round(scale * WORLD_PATTERN_PERIOD);
	const float3 cells = lerp(WORLD_PATTERN_PERIOD, rounded, step(0.5, rounded));
	const float3 p = pattern_P * (rounded / WORLD_PATTERN_PERIOD) + offset;
	const float3 i = floor(p);
	const float3 f = p - i;
	const float3 u = f * f * (3.0 - 2.0 * f);
	const float3 a = i - cells * floor(i / cells);
	const float3 b = (a + 1) * step(a + 1.5, cells);
	return lerp(
		lerp(lerp(dot(WorldGradient(a), f), dot(WorldGradient(float3(b.x, a.y, a.z)), f - float3(1, 0, 0)), u.x),
			lerp(dot(WorldGradient(float3(a.x, b.y, a.z)), f - float3(0, 1, 0)), dot(WorldGradient(float3(b.x, b.y, a.z)), f - float3(1, 1, 0)), u.x), u.y),
		lerp(lerp(dot(WorldGradient(float3(a.x, a.y, b.z)), f - float3(0, 0, 1)), dot(WorldGradient(float3(b.x, a.y, b.z)), f - float3(1, 0, 1)), u.x),
			lerp(dot(WorldGradient(float3(a.x, b.y, b.z)), f - float3(0, 1, 1)), dot(WorldGradient(b), f - float3(1, 1, 1)), u.x), u.y), u.z);
}

// The tangent basis of the flat face, where the texture lies on the world (AddVertex in sim/vsChunkMesher.cpp). The
//	normal of the vertices turns by 45 degrees across the chamfer, and with it the shift of the parallax mapping: on a strip
//	narrower than the shift it drew the texture out to streaks, most of all in the inner corners.
inline float3x3 GetFaceBasis(int face_axis, float3 N)
{
	return face_axis == 1 ? float3x3(0, 0, 1, 0, -1, 0, N.x < 0 ? -1 : 1, 0, 0) :
		face_axis == 2 ? float3x3(1, 0, 0, 0, 0, 1, 0, N.y < 0 ? -1 : 1, 0) :
		float3x3(1, 0, 0, 0, -1, 0, 0, 0, N.z < 0 ? -1 : 1);
}

// VoxelSandbox: the thing a hand aims at takes on the color of the glow and shines in it: what lies in the upright cylinder
//	place (its middle, its radius); glow: the color and half its height (WeatherComponent::focusPlace). Called once for each
//	hand, not in a loop: an index into the weather made the Vulkan driver compile every material for minutes.
void FocusGlow(float3 P, float4 place, float4 glow, inout half4 base_color, inout half3 emissive)
{
	const float strength = max(glow.r, max(glow.g, glow.b));
	[branch]
	if (strength > 0)
	{
		const float inside = smoothstep(1, 0.8, length(P.xz - place.xz) / place.w) * step(abs(P.y - place.y), glow.w);
		base_color.rgb = lerp(base_color.rgb, half3(glow.rgb / strength), half(saturate(strength * 0.6) * inside));
		emissive += half3(glow.rgb * inside * (0.25 + dot(base_color.rgb, 0.33)));
	}
}

// VoxelSandbox: where the grid of the world is unstable (docs/LORE_TECH_PLAN.md §5.2), the lines of the block grid
//	(0.5 m) glow faintly on the faces of the blocks, in patches that drift up and flicker block by block. amount: 0 to 1
//	(ShaderWeather::grid_shimmer). N: the normal of the face, picks the two directions of the lines.
half3 GridShimmer(float3 P, float3 N, float amount, float time)
{
	const float3 cell = P * 2; // in blocks
	const float3 n = abs(N);
	const float3 to_line = abs(frac(cell + 0.5) - 0.5); // 0 on a line, 0.5 in the middle of a block
	const float3 footprint = fwidth(cell);
	const bool x_face = n.x > n.y && n.x > n.z, y_face = !x_face && n.y > n.z;
	const float2 d = x_face ? to_line.yz : y_face ? to_line.xz : to_line.xy;
	const float2 pixel = x_face ? footprint.yz : y_face ? footprint.xz : footprint.xy;
	// A thin line with a soft glow around it; lines thinner than a pixel fade out instead of flickering in the distance
	const float WIDTH = 0.03, GLOW = 0.14;
	const float2 core = saturate(1 - d / max(WIDTH, pixel)) * saturate(WIDTH / max(pixel, 1e-5));
	const float2 glow = saturate(1 - d / GLOW) * saturate(GLOW / max(pixel * 2, 1e-5));
	const float line_light = max(max(core.x, core.y), 0.15 * max(glow.x * glow.x, glow.y * glow.y));
	[branch]
	if (line_light <= 0)
		return 0;
	// The patches where the grid shows (about a third of the ground at full strength, drifting slowly), and each block
	//	flickers on its own
	const float patches = smoothstep(0.3, 0.6, WorldNoise(P, 0.22, float3(0.3, -time * 0.12, 0.7)) + amount * 0.25 - 0.1);
	const float3 block = floor(cell + 0.5 * N);
	const float seed = float(WorldHash(int3(block)).x >> 8u) / 16777215.0;
	const float flicker = 0.55 + 0.45 * sin(time * (3 + 5 * seed) + seed * 40);
	const half3 color = half3(0.62, 0.50, 1.0);
	return color * (half)(line_light * patches * flicker * amount * 0.8);
}

// Bends the normal of a flat surface towards its outer edges, as if the edges were rounded with a circle
//	(MaterialComponent::SetEdgeBevel()), the outline of the mesh stays sharp:
//	The angle grows linearly from 0 at the given width to 45 degrees at the edge, where it meets the bent normal of the
//	other face of the edge, so the light goes around the edge without a break. At a corner both directions add up.
//	Inner edges are not rounded. The directions to the edges come from the screen derivatives, so the faces don't have
//	to be aligned to any axis.
float3 EdgeBevelNormal(float3 N, float3 P, float2 encoded, float width)
{
	const float2 distance = DecodeEdgeDistance(encoded);
	const float2 convex = 1 - IsEdgeConcave(encoded);
	const float3 P_dx = ddx(P);
	const float3 P_dy = ddy(P);
	const float2 distance_dx = ddx(distance);
	const float2 distance_dy = ddy(distance);

	float2 amount = saturate(1 - distance / width) * convex;
	// Thinner than a few pixels the rounding would only flicker in the highlights:
	const float2 meters_per_pixel = max(sqrt(distance_dx * distance_dx + distance_dy * distance_dy), 1e-6);
	amount *= saturate(width / meters_per_pixel * 0.5 - 0.5);
	[branch]
	if (!any(amount > 0))
		return N;

	// The gradients of the distances along the surface point away from the edges:
	const float3 r1 = cross(P_dy, N);
	const float3 r2 = cross(N, P_dx);
	const float det = dot(P_dx, r1);
	if (abs(det) < 1e-20)
		return N;
	const float3 gradient_u = (distance_dx.x * r1 + distance_dy.x * r2) / det;
	const float3 gradient_v = (distance_dx.y * r1 + distance_dy.y * r2) / det;
	const float3 to_edge_u = -gradient_u / max(length(gradient_u), 1e-6);
	const float3 to_edge_v = -gradient_v / max(length(gradient_v), 1e-6);

	const float2 bend = tan(amount * (PI * 0.25));
	return normalize(N + to_edge_u * bend.x + to_edge_v * bend.y);
}

// A liquid flowing along its mesh (MaterialComponent::SetVertexFlow()): the second uv set is the flow in uv per second. The
//	maps are read at two places shifted along the flow, half a cycle apart, and crossfaded (flow map technique)
struct LiquidFlow
{
	float2 uv0;
	float2 uv1;
	half weight0;
};
inline bool IsFlowing(float2 flow)
{
	return dot(flow, flow) > 1e-8;
}

// The gusts of the wind field (windCS.hlsl: gust_noise), the same pattern that bends the plants, 0 to 1. uv: in the tiles
//	of the wind field, cells: per tile, a power of two
inline half WaterGustNoise(float2 uv, uint cells)
{
	const float2 p = frac(uv) * cells;
	const uint2 cell = uint2(p);
	float2 t = frac(p);
	t = t * t * (3.0 - 2.0 * t);
	const uint mask = cells - 1u;
	const uint2 corners[4] = { cell, (cell + uint2(1, 0)) & mask, (cell + uint2(0, 1)) & mask, (cell + 1u) & mask };
	float values[4];
	[unroll]
	for (int i = 0; i < 4; ++i)
	{
		uint seed = corners[i].x + corners[i].y * 57u;
		seed = (seed ^ 61u) ^ (seed >> 16u);
		seed *= 0x27d4eb2du;
		values[i] = float((seed ^ (seed >> 15u)) & 65535u) / 65535.0;
	}
	return (half)lerp(lerp(values[0], values[1], t.x), lerp(values[2], values[3], t.x), t.y);
}
// cycle: seconds until a layer starts again
inline LiquidFlow GetLiquidFlow(float2 uv, float2 flow, float cycle = 1.6)
{
	const float t = GetTime() / cycle;
	const float phase0 = frac(t);
	const float phase1 = frac(t + 0.5);
	LiquidFlow result;
	result.uv0 = uv - flow * (phase0 * cycle);
	result.uv1 = uv - flow * (phase1 * cycle) + float2(0.37, 0.61);
	result.weight0 = (half)(1 - abs(2 * phase0 - 1));
	return result;
}

// How near a point is to the border between the cells of a pattern of wandering points (one in each unit square), 0 on
//	the border
//	period: the number of cells after which the pattern repeats
inline float CausticCellBorder(float2 p, float t, float period)
{
	const float2 cell = floor(p);
	const float2 f = p - cell;
	float nearest = 8, second = 8;
	[unroll]
	for (int y = -1; y <= 1; ++y)
	{
		[unroll]
		for (int x = -1; x <= 1; ++x)
		{
			float2 c = cell + float2(x, y);
			c -= period * floor(c / period);
			uint h = uint(c.x) * 0x8da6b343u ^ uint(c.y) * 0xd8163841u;
			h = (h ^ (h >> 15)) * 0x2c1b3c6du;
			h ^= h >> 12;
			const float2 random = float2(h & 0xFFFF, h >> 16) / 65535.0;
			const float2 center = float2(x, y) + 0.5 + 0.38 * sin(t * (0.6 + 0.5 * random.yx) + 6.2832 * random);
			const float d = length(center - f);
			second = d < nearest ? nearest : min(second, d);
			nearest = min(nearest, d);
		}
	}
	return second - nearest;
}

// The light of the sun focused by the waves on the ground under water: organic wandering light filaments generated from
//	domain-warped wave interference across two drifting scales, 0 to 1. It repeats after WORLD_PATTERN_PERIOD
inline half WaterCaustics(float2 p, float t)
{
	const float2 warp =
		float2(sin(p.y * (1499 * WORLD_WAVE) + t * 1.15), cos(p.x * (1369 * WORLD_WAVE) - t * 0.95)) * 0.14 +
		float2(cos((p.x + p.y) * (2347 * WORLD_WAVE) - t * 1.7), sin((p.x - p.y) * (2216 * WORLD_WAVE) + t * 1.5)) * 0.06;
	const float2 wp = p + warp;
	const float a = CausticCellBorder(wp * (11878 / WORLD_PATTERN_PERIOD), t * 0.95, 11878);
	const float b = CausticCellBorder(float2(wp.y, -wp.x) * (8602 / WORLD_PATTERN_PERIOD) + 7.3 - warp * 0.6, t * 0.72, 8602);
	const float filA = pow(smoothstep(0.32, 0.0, a), 2.2);
	const float filB = pow(smoothstep(0.34, 0.0, b), 2.2);
	return (half)saturate(filA * 0.78 + filB * 0.58 + filA * filB * 0.35);
}

// Fast integer 3D hash & Perlin edge-gradient noise (precision-stable at arbitrary world coordinates):
inline uint OreWangHash(uint h)
{
	h = (h ^ 61u) ^ (h >> 16u);
	h *= 9u;
	h = h ^ (h >> 4u);
	h *= 0x27d4eb2du;
	h = h ^ (h >> 15u);
	return h;
}

inline uint OreHash3(int3 c)
{
	const uint3 uc = asuint(c);
	return OreWangHash(uc.x * 0x8da6b343u ^ uc.y * 0xd8163841u ^ uc.z * 0xcb1ab31fu);
}

// The cracks in ice: how far a point is from the border between cells of random points, in cells (0 on a crack). It
//	repeats after period cells
inline float IceCracks(float2 p, float period)
{
	const float2 cell = floor(p);
	const float2 at = p - cell;
	float nearest = 8, second = 8;
	[unroll]
	for (int y = -1; y <= 1; ++y)
	{
		[unroll]
		for (int x = -1; x <= 1; ++x)
		{
			float2 c = cell + float2(x, y);
			c -= period * floor(c / period);
			const uint h = OreHash3(int3(c.x, 91, c.y));
			const float2 to = float2(x, y) + float2(h & 0xFFFFu, h >> 16u) / 65535.0 - at;
			const float d = dot(to, to);
			second = d < nearest ? nearest : min(second, d);
			nearest = min(nearest, d);
		}
	}
	return sqrt(second) - sqrt(nearest);
}

inline float OreGradDot(uint h, float3 d)
{
	const uint g = h & 15u;
	const float u = g < 8u ? d.x : d.y;
	const float v = g < 4u ? d.y : ((g == 12u || g == 14u) ? d.x : d.z);
	return ((g & 1u) == 0u ? u : -u) + ((g & 2u) == 0u ? v : -v);
}

inline float OreNoise3D(float3 p)
{
	const int3 i = int3(floor(p));
	const float3 f = p - float3(i);
	const float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	const float c000 = OreGradDot(OreHash3(i + int3(0, 0, 0)), f - float3(0, 0, 0));
	const float c100 = OreGradDot(OreHash3(i + int3(1, 0, 0)), f - float3(1, 0, 0));
	const float c010 = OreGradDot(OreHash3(i + int3(0, 1, 0)), f - float3(0, 1, 0));
	const float c110 = OreGradDot(OreHash3(i + int3(1, 1, 0)), f - float3(1, 1, 0));
	const float c001 = OreGradDot(OreHash3(i + int3(0, 0, 1)), f - float3(0, 0, 1));
	const float c101 = OreGradDot(OreHash3(i + int3(1, 0, 1)), f - float3(1, 0, 1));
	const float c011 = OreGradDot(OreHash3(i + int3(0, 1, 1)), f - float3(0, 1, 1));
	const float c111 = OreGradDot(OreHash3(i + int3(1, 1, 1)), f - float3(1, 1, 1));
	const float x00 = lerp(c000, c100, u.x);
	const float x10 = lerp(c010, c110, u.x);
	const float x01 = lerp(c001, c101, u.x);
	const float x11 = lerp(c011, c111, u.x);
	return lerp(lerp(x00, x10, u.y), lerp(x01, x11, u.y), u.z);
}

// The same, it repeats after period cells
inline float OreNoise3D(float3 p, float period)
{
	const float3 cell = floor(p);
	const float3 f = p - cell;
	const float3 first = cell - period * floor(cell / period);
	const int3 i = int3(first);
	const int3 j = int3((first + 1) * step(first + 1.5, period));
	const float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	const float c000 = OreGradDot(OreHash3(int3(i.x, i.y, i.z)), f - float3(0, 0, 0));
	const float c100 = OreGradDot(OreHash3(int3(j.x, i.y, i.z)), f - float3(1, 0, 0));
	const float c010 = OreGradDot(OreHash3(int3(i.x, j.y, i.z)), f - float3(0, 1, 0));
	const float c110 = OreGradDot(OreHash3(int3(j.x, j.y, i.z)), f - float3(1, 1, 0));
	const float c001 = OreGradDot(OreHash3(int3(i.x, i.y, j.z)), f - float3(0, 0, 1));
	const float c101 = OreGradDot(OreHash3(int3(j.x, i.y, j.z)), f - float3(1, 0, 1));
	const float c011 = OreGradDot(OreHash3(int3(i.x, j.y, j.z)), f - float3(0, 1, 1));
	const float c111 = OreGradDot(OreHash3(int3(j.x, j.y, j.z)), f - float3(1, 1, 1));
	const float x00 = lerp(c000, c100, u.x);
	const float x10 = lerp(c010, c110, u.x);
	const float x01 = lerp(c001, c101, u.x);
	const float x11 = lerp(c011, c111, u.x);
	return lerp(lerp(x00, x10, u.y), lerp(x01, x11, u.y), u.z);
}

// VoxelSandbox: the ragged borders between the grounds and between the rocks (sim/vsSurfaceFringe.h of the game, which writes
//	the bits: FringeBits). Where two blocks meet in one plane, the material of the one reaches over the other in small
//	voxels. Every pixel takes one of the two materials, none reads both.
struct SurfaceFringe
{
	static const uint TINT_OTHER = 1u << 10u;
	static const uint TINT_OWN = 1u << 11u;
	static const uint VALID = 1u << 12u;

	// Whether the other surface covers this pixel. The border runs in steps along a grid of small voxels, all pixels of one
	//	get the same answer. axis: of the face, 0 to 2; ore: over an ore it reaches only half as far, a single block of it
	//	between others must stay in sight
	static bool IsCovered(uint code, float3 pattern_P, uint axis, float dist, float end, bool ore)
	{
		static const float CELLS = 8.0; // voxels per block and side, 6.25 cm
		// The place in the block, from 0 to 1 along the two axes after the one of the face. At the sides of the block (it
		//	overlaps the next ones by a millimeter) the odd bits tell which block is meant:
		const float2 blocks = (axis == 0 ? pattern_P.yz : axis == 1 ? pattern_P.zx : pattern_P.xy) * 2.0;
		const float2 odd = float2((code >> 8u) & 1u, (code >> 9u) & 1u);
		const float2 place = blocks - (2.0 * floor((blocks - odd + 0.5) * 0.5) + odd);
		const float2 low = (min(floor(saturate(place) * CELLS), CELLS - 1.0) + 0.5) / CELLS;
		const float2 high = 1.0 - low;
		float d = 1.0;
		if (code & 1u) d = min(d, low.x);
		if (code & 2u) d = min(d, high.x);
		if (code & 4u) d = min(d, low.y);
		if (code & 8u) d = min(d, high.y);
		if (code & 16u) d = min(d, length(low));
		if (code & 32u) d = min(d, length(float2(high.x, low.y)));
		if (code & 64u) d = min(d, length(float2(low.x, high.y)));
		if (code & 128u) d = min(d, length(high));
		// How far it can reach, in blocks of half a meter. Towards the end the border gets straight:
		const float reach = (ore ? 0.23 : 0.46) * saturate((end - dist) / (0.35 * end));
		[branch]
		if (d >= reach)
			return false;
		// Tongues of about 30 cm, with single voxels missing or added at their rims. The noise is that of the middle of the
		//	voxel, along the axis of the face that of the plane between the blocks (the chamfer leaves it a little):
		const float2 cell = (floor(blocks * CELLS) + 0.5) / CELLS;
		const float plane = round(pattern_P[axis] * 2.0);
		const float3 P = 0.5 * (axis == 0 ? float3(plane, cell) : axis == 1 ? float3(cell.y, plane, cell.x) : float3(cell, plane));
		const float tongues = OreNoise3D(P * 3.25 + float3(7.3, 1.9, 4.6), 13312);
		const float crumbs = OreNoise3D(P * 12.0 + float3(2.1, 8.4, 5.7), 49152);
		return d < reach * saturate(0.5 + 0.95 * tongues + 0.6 * crumbs);
	}
};

// World-space variation for tiled block materials, only against the repetition of the tiles. It stays faint: the textures
//	(mostly photogrammetry scans) carry their own variation and FlattenTiledColor() takes the coarse light and dark areas out
//	of a tile. Spots of 12-40 m with up to 70 % drew a pattern of clouds over the whole land, from afar the details of the
//	textures average out and only the spots were left.
// Uses the continuous 3D gradient noise, so it remains seamless across block faces and chunk borders. RGB only; alpha and
//	PBR channels stay untouched.
inline half3 ApplyBlockWorldColorNoise(half3 color, float3 pattern_P)
{
	// About 2.7 m, close to the size of a texture tile (2 m, granite 2.55 m) but no multiple of it, so it blurs the grid of the tiles:
	const float n_small = OreNoise3D(pattern_P * (1516 / WORLD_PATTERN_PERIOD) + float3(5.3, 23.9, 14.2), 1516);
	// About 12.5 m, so that a wide surface isn't one even color:
	const float n_near = OreNoise3D(pattern_P * (328 / WORLD_PATTERN_PERIOD) + float3(11.7, 3.1, 7.9), 328);

	// Luminance, plus a slight warm/cool shift. The noise mostly stays within +-0.3, a few percent:
	const float luminance = 1.0 + n_small * 0.10 + n_near * 0.06;
	const float warm = n_near * 0.02;
	const half3 tint = (half3)(float3(luminance + warm, luminance, luminance - warm));
	return color * tint;
}

// Takes the coarse light and dark areas out of a tiled color texture, they are what shows the grid of the tiles from afar.
//	The texture blurred to 8x8 texels per tile is divided out and replaced by the mean color, the details stay.
inline half3 FlattenTiledColor(ShaderTextureSlot slot, SamplerState sam, float4 uvsets, half3 color)
{
	[branch]
	if (slot.sparse_residencymap_descriptor >= 0)
		return color;
	float2 dim;
	slot.GetTexture().GetDimensions(dim.x, dim.y);
	const float2 uv = (slot.GetUVSet() == 0 ? uvsets.xy : uvsets.zw) * dim;
	const float2 dx = ddx_coarse(uv);
	const float2 dy = ddy_coarse(uv);
	const float major = max(dot(dx, dx), dot(dy, dy));
	const float minor = max(min(dot(dx, dx), dot(dy, dy)), major / (16.0 * 16.0)); // anisotropic filtering
	const float lod = 0.5 * log2(max(minor, 1.0));
	const float lod_coarse = max(lod, log2(max(dim.x, dim.y) / 8.0)); // not sharper than the color, or far away the details go
	const float3 coarse = slot.SampleLevel(sam, uvsets, lod_coarse).rgb;
	const float3 mean = slot.SampleLevel(sam, uvsets, 16.0).rgb; // the last mip
	const float3 ratio = clamp(mean / max(coarse, 0.002), 0.5, 2.0);
	return color * (half3)lerp(1.0, ratio, 0.9);
}

// Jittered 2x2x2 3D angular mineral-clast pod field (single flat 8-cell loop, seamless across cell borders for radius < 0.60):
inline float OrePockets3D(float3 p, float blocky, float pres_min)
{
	const int3 base = int3(floor(p - 0.5));
	const float inv_span = 1.0 / max(1.0 - pres_min, 1e-4);
	float best = 0.0;
	[loop]
	for (uint ci = 0u; ci < 8u; ++ci)
	{
		const int3 cid = base + int3(int(ci & 1u), int((ci >> 1u) & 1u), int(ci >> 2u));
		const uint h = OreHash3(cid);
		const float pres = float(h & 0xFFu) * (1.0 / 255.0);
		if (pres > pres_min)
		{
			const float rx = float((h >> 8u) & 0xFFu) * (1.0 / 255.0);
			const float ry = float((h >> 16u) & 0xFFu) * (1.0 / 255.0);
			const float rz = float((h >> 24u) & 0xFFu) * (1.0 / 255.0);
			const float3 ctr = float3(cid) + float3(0.22 + 0.56 * rx, 0.22 + 0.56 * ry, 0.22 + 0.56 * rz);
			float3 d = p - ctr;
			const float txy = (frac(rx * 13.7) - 0.5) * 0.42;
			const float tzy = (frac(rz * 17.3) - 0.5) * 0.42;
			const float txz = (frac(ry * 11.1) - 0.5) * 0.62;
			d = float3(d.x + txz * d.z - txy * d.y, d.y + txy * d.x + tzy * d.z, d.z - txz * d.x - tzy * d.y);
			const float3 stretch = float3(
				0.68 + 0.64 * frac(rx * 7.3),
				0.68 + 0.64 * frac(ry * 5.7),
				0.68 + 0.64 * frac(rz * 9.1)
			);
			const float3 ds = abs(d) * stretch;
			const float d_l1 = (ds.x + ds.y + ds.z) * 0.61;
			const float d_linf = max(ds.x, max(ds.y, ds.z));
			const float dist = (1.0 - blocky) * d_l1 + blocky * d_linf;
			const float size_mul = 0.72 + 0.56 * saturate((pres - pres_min) * inv_span);
			const float t = saturate(1.0 - dist / (0.60 * size_mul));
			if (t > 0.0)
			{
				best = max(best, pow(t, 0.46));
			}
		}
	}
	return best;
}

// Continuous world-space 3D angular mineral-clast & bedded-pocket field for MaterialComponent::SetOreOverlay():
//	unified coal-style compact cleaved inclusions across all non-gem ores, scaling cell occupancy & size with geological abundance
// Coal breaks along its cleat as in a seam face: tall upright columns 5 to 16 cm wide between deep, dark joints, which
//	run on through a tier of about 40 cm and change spacing, offset and lean (up to about 10 degrees) from tier to
//	tier; they wander and are hackly, and a quarter of them is missing. The bedding shows only as faint, broken
//	partings every 7.5 cm or so. Each column has its own height and its faces are fluted, upright prisms; now and then
//	a column has broken out. Returns how high this point stands (0 in a joint, up to about 1 on a column) and its
//	gradient per meter. Joints along the face's own normal are left out, they would cover the whole face.
inline float CoalCleatBlocks(float3 P, float seed, float3 N_axes, out float3 grad)
{
	const float3 n_off = float3(seed * 1.3, seed * 2.9, seed * 0.7);
	const float3 Pw = P
		+ 0.016 * float3(OreNoise3D(P * float3(9.0, 2.5, 9.0) + n_off), 0.0, OreNoise3D(P * float3(9.0, 2.5, 9.0) + n_off + 31.1))
		+ 0.006 * float3(OreNoise3D(P * 26.0 + n_off + 5.3), 0.0, OreNoise3D(P * 26.0 + n_off + 41.7))
		+ float3(0.0, 0.020 * OreNoise3D(P * 3.1 + n_off + 17.3), 0.0);
	const float2 dip = float2(0.10 * sin(seed * 2.1 + 0.8), 0.10 * cos(seed * 2.1 + 0.8));
	const float yd = Pw.y + dip.x * Pw.x + dip.y * Pw.z;
	const float bed = 0.075;
	const float tier_h = 0.40;
	const float cy = yd / bed + 0.37 * seed;
	// (the tiers end at ragged heights, not all columns on one line)
	const float ct = (yd + 0.14 * OreNoise3D(Pw * float3(7.0, 0.5, 7.0) + n_off + 63.1)) / tier_h + 0.53 * seed;
	const float lt = floor(ct);
	const int iseed = (int)(seed * 13.0);
	const uint hl = OreHash3(int3(91, (int)lt, iseed));
	const uint hl2 = OreHash3(int3(93, (int)lt, iseed));
	const float span_x = 0.05 + 0.11 * ((hl2 & 0xFFu) / 255.0);
	const float span_z = 0.05 + 0.11 * ((hl & 0xFFu) / 255.0);
	const float2 lean = 0.18 * (float2((hl2 >> 8u) & 0xFFu, (hl >> 16u) & 0xFFu) / 255.0 - 0.5) * 2.0;
	const float y_in_tier = (frac(ct) - 0.5) * tier_h;
	const float3 c = float3((Pw.x + lean.x * y_in_tier) / span_x + ((hl2 >> 16u) & 0xFFu) / 255.0, cy,
		(Pw.z + lean.y * y_in_tier) / span_z + ((hl >> 8u) & 0xFFu) / 255.0);
	const float3 cell = floor(c);
	const float3 f = c - cell;
	const float3 size_m = float3(span_x, bed, span_z);
	// (which joint is the nearer one on each axis, and is it there at all)
	const int3 joint = int3(cell) + int3(f.x < 0.5 ? 0 : 1, f.y < 0.5 ? 0 : 1, f.z < 0.5 ? 0 : 1);
	const uint hx = OreHash3(int3(joint.x, (int)lt, iseed + 5));
	const uint hy = OreHash3(int3(joint.y, (int)floor(Pw.x * 4.0 + Pw.z * 4.0), iseed + 9));
	const uint hz = OreHash3(int3(joint.z, (int)lt, iseed + 3));
	const float3 missing = float3((hx & 0xFFu) < 64u ? 1.0 : 0.0, (hy & 0xFFu) < 225u ? 1.0 : 0.0, (hz & 0xFFu) < 64u ? 1.0 : 0.0);
	// (the upright joints open wide and deep, the partings stay hairlines)
	const float3 to_face = min(f, 1.0 - f) * size_m * float3(1.0, 2.2, 1.0) + (N_axes + missing) * 1.0;
	const float3 away = float3(f.x < 0.5 ? 1.0 : -1.0, f.y < 0.5 ? 2.2 : -2.2, f.z < 0.5 ? 1.0 : -1.0);
	float d = to_face.x;
	float3 grad_d = float3(away.x, 0, 0);
	if (to_face.y < d) { d = to_face.y; grad_d = float3(0, away.y, 0); }
	if (to_face.z < d) { d = to_face.z; grad_d = float3(0, 0, away.z); }
	const float e1 = 0.0070 + 0.0170 * (((hx ^ hz) >> 8u & 0xFFu) / 255.0);
	const float e0 = 0.30 * e1;
	const float t = saturate((d - e0) / (e1 - e0));
	const float s = t * t * (3.0 - 2.0 * t);
	const float ds = (t > 0.0 && t < 1.0) ? 6.0 * t * (1.0 - t) / (e1 - e0) : 0.0;
	// (a column is the same from the bottom to the top of its tier)
	const int3 col = int3((int)cell.x, (int)lt, (int)cell.z);
	const uint hb = OreHash3(col + int3(0, 0, (int)(seed * 7.0)));
	const uint hb2 = OreHash3(col + int3(3, 11, (int)(seed * 7.0)));
	const float hc = (((hb >> 4u) & 0xFu) < 2u) ? 0.38 : 0.62 + 0.38 * ((hb & 0xFFu) / 255.0);
	// (the faces of a column are upright prisms: they tilt sideways, hardly up or down)
	const float3 keep = (1.0 - N_axes) * float3(1.0, 0.25, 1.0);
	const float3 t1 = (float3((hb >> 8u) & 0xFFu, (hb >> 16u) & 0xFFu, hb >> 24u) / 255.0 - 0.5) * 8.0 * keep;
	const float3 t2 = (float3(hb2 & 0xFFu, (hb2 >> 8u) & 0xFFu, (hb2 >> 16u) & 0xFFu) / 255.0 - 0.5) * 11.0 * keep;
	const float3 q = float3(f.x - 0.5, frac(ct) - 0.5, f.z - 0.5) * float3(span_x, tier_h, span_z);
	const float p1 = dot(t1, q);
	const float p2 = dot(t2, q) + 0.15 * ((hb2 >> 24u) / 255.0 - 0.5);
	const float plane = min(p1, p2);
	const float3 tilt = (p1 < p2) ? t1 : t2;
	// (a steeply tilted face must not fall below the joints: a negative height broke the shading into flat black
	//	patches with white spots)
	const float top_raw = hc + plane;
	const float top = max(top_raw, 0.08);
	grad = (top_raw > 0.08 ? s * tilt : 0) + top * ds * grad_d;
	return s * top;
}

inline float EvalOreVeinField(float3 P, float coverage, float scale, float style_blend, float seed)
{
	const bool is_coal = (style_blend < 0.07);
	const bool is_noble_metal = (style_blend >= 0.08 && style_blend <= 0.19);
	const float bed_y = is_coal ? 1.38 : (is_noble_metal ? 0.92 : (1.26 - 0.26 * saturate(style_blend * (1.0 / 0.80))));
	const float xz_s = is_coal ? 0.90 : 0.96;
	const float3 s_off = float3(seed * 13.7, seed * 29.3, seed * 41.9);
	const float3 q0 = float3(P.x * xz_s, P.y * bed_y, P.z * xz_s) * scale + s_off;

	const float3 w1 = float3(
		OreNoise3D(q0 * 0.58 + float3(1.7, 9.2, 4.1)),
		OreNoise3D(q0 * 0.58 + float3(8.3, 2.8, 6.5)),
		OreNoise3D(q0 * 0.58 + float3(3.4, 7.1, 1.9))
	);
	const float3 w2 = float3(
		OreNoise3D(q0 * 1.95 + w1 * 0.35 + float3(5.1, 2.2, 8.8)),
		OreNoise3D(q0 * 1.95 + w1 * 0.35 + float3(1.4, 6.9, 3.7)),
		OreNoise3D(q0 * 1.95 + w1 * 0.35 + float3(9.6, 4.3, 2.1))
	);
	const float3 w2_fold = abs(w2) * 2.0 - 0.5;
	const float3 qp = q0 + float3(0.26, 0.15, 0.26) * w1 + float3(0.16, 0.11, 0.16) * w2_fold;

	const float abund = saturate((coverage - 0.175) * (1.0 / 0.180));
	const float pres_min = 0.52 - 0.32 * abund;
	const float pres_sat = min(pres_min + 0.05 * (1.0 - abund), 0.60);
	const float blocky = is_coal ? 0.68 : (0.58 + 0.12 * saturate(style_blend * (1.0 / 0.75)));

	const float p_main = OrePockets3D(qp, blocky, pres_min);
	const float p_sat = OrePockets3D(qp * 1.65 + float3(14.2, 7.6, 3.9), blocky, pres_sat);

	const float bed_fold = q0.y * 0.95 + 0.55 * OreNoise3D(q0 * float3(0.45, 0.35, 0.45) + float3(2.2, 6.1, 8.4));
	const float cluster = clamp(0.95 + 0.12 * sin(bed_fold * 2.2) + 0.15 * OreNoise3D(P * 1.35 + s_off * 0.29), 0.84, 1.12);

	const float crag = (1.0 - abs(OreNoise3D(qp * float3(4.6, 5.0, 4.6) + float3(2.3, 8.7, 5.1))) * 2.0) * 0.092
		+ OreNoise3D(qp * float3(10.8, 11.5, 10.8) - float3(6.1, 1.9, 9.4)) * 0.050;

	if (is_noble_metal)
	{
		// Ragged, angular fracture-intersection seams & wispy offshoots (no smooth banana curves, no 30 cm sheets):
		const float3 qv = qp * float3(1.42, 1.18, 1.42) + w2_fold * 0.14;
		const float n1 = OreNoise3D(qv + float3(3.7, 1.9, 6.3))
			+ 0.32 * OreNoise3D(qv * 2.70 + float3(1.3, 6.8, 4.2));
		const float n2 = OreNoise3D(qv * 1.24 + float3(9.2, 5.7, 1.4))
			+ 0.30 * OreNoise3D(qv * 2.90 + float3(7.4, 2.1, 8.6));
		const float d_a = abs(n1) + 0.36 * abs(n2);
		const float vein_a = 1.0 - d_a * 1.66;

		const float n3 = OreNoise3D(qv * 2.35 + float3(8.1, 4.4, 2.7));
		const float n4 = OreNoise3D(qv * 2.70 + float3(2.5, 7.8, 5.9));
		const float d_b = abs(n3) + 0.40 * abs(n4);
		const float branch_gate = saturate(1.22 - abs(n1) * 2.8);
		const float vein_b = (1.0 - d_b * 1.96) * branch_gate;

		const float pinch = OreNoise3D(qv * 3.10 + float3(5.4, 8.9, 3.2)) * 0.044;
		const float pocket_env = lerp(0.85, 1.03, smoothstep(0.05, 0.50, max(p_main, 0.88 * p_sat)));
		const float p_vein = saturate(max(vein_a, vein_b * 0.96) * pocket_env + pinch);
		return saturate(p_vein + crag * 0.85 * smoothstep(0.48, 0.80, p_vein));
	}

	const float p_core = max(p_main, 0.80 * p_sat) * cluster;
	return saturate(p_core + crag * smoothstep(0.36, 0.64, p_core));
}

// Composite 3D physical depth (in meters; 0 at host rock top, >0 inward into rock/furrow, <0 protruding outward):
inline float EvalOreCompositeDepth(
	float2 uv,
	float2 uv0,
	float s0,
	float2 grad_s_uv,
	bool has_disp,
	Texture2D<half4> disp_tex,
	Texture2D<half4> sheen_tex,
	float2 uv_dx,
	float2 uv_dy,
	float2 ore_uv_off,
	float uv_scale,
	float2 ore_dx,
	float2 ore_dy,
	float host_relief_m,
	float groove_w,
	float groove_depth_m,
	float base_lift_m,
	float crystal_amp_m,
	bool is_coal,
	bool is_noble_metal,
	float3 P0,
	float3 T_unit,
	float3 B_unit,
	float3 N_abs,
	float meters_per_uv,
	float ore_seed
)
{
	const float2 duv = uv - uv0;
	const float s = s0 + dot(grad_s_uv, duv);
	const float u_g = saturate(-s / groove_w);
	const float h_rock = has_disp ? (float)disp_tex.SampleGrad(sampler_linear_wrap, uv, uv_dx, uv_dy).r : 0.5;
	const float rock_give = 0.68 + 0.64 * (1.0 - h_rock);
	const float g_furrow = (1.0 - u_g) * (1.0 - u_g) * rock_give;
	const float Z_host = host_relief_m * (1.0 - h_rock) + groove_depth_m * g_furrow;

	if (s <= -0.034)
	{
		return Z_host;
	}

	const float crown_w = is_noble_metal ? 0.055 : 0.090;
	const float u_c = saturate(s / crown_w);
	const float crown = 1.0 - (1.0 - u_c) * (1.0 - u_c) * (1.0 - 0.35 * u_c);
	const float h_tex = (float)sheen_tex.SampleGrad(sampler_objectshader, uv * uv_scale + ore_uv_off, ore_dx, ore_dy).a;
	float h_detail = h_tex;
	if (is_coal)
	{
		float3 dummy_g;
		const float3 P_uv = P0 + (T_unit * duv.x + B_unit * duv.y) * meters_per_uv;
		const float blk = CoalCleatBlocks(P_uv, ore_seed, N_abs, dummy_g);
		h_detail = 0.62 * saturate(blk) + 0.38 * h_tex;
	}
	const float h_edge_gain = is_noble_metal ? 0.028 : 0.020;
	const float rock_edge_gain = is_noble_metal ? 0.024 : 0.024;
	const float s_edge = s + (h_detail - 0.42) * h_edge_gain - (h_rock - 0.50) * rock_edge_gain;
	const float emerge = smoothstep(-0.014, 0.016, s_edge);
	if (is_noble_metal)
	{
		// Flush rock-embedded metallic seam (carries host rock contour with striated/hackly micro-relief, zero convex pillow):
		const float Z_flush = Z_host - crown * (crystal_amp_m * (h_detail - 0.35));
		return lerp(Z_host, Z_flush, emerge);
	}
	const float Z_ore_top = (0.46 * host_relief_m + 0.55 * groove_depth_m) - crown * (base_lift_m + crystal_amp_m * h_detail);
	return lerp(Z_host, min(Z_host, Z_ore_top), emerge);
}

inline float3 OreGradVec(uint h)
{
	const uint g = h & 15u;
	const float sx = (g & 1u) == 0u ? 1.0 : -1.0;
	const float sy = (g & 2u) == 0u ? 1.0 : -1.0;
	if (g < 4u) return float3(sx, sy, 0.0);
	if (g < 8u) return float3(sx, 0.0, sy);
	if (g < 12u) return float3(0.0, sx, sy);
	if (g == 12u) return float3(1.0, 1.0, 0.0);
	if (g == 13u) return float3(-1.0, 1.0, 0.0);
	if (g == 14u) return float3(0.0, -1.0, 1.0);
	return float3(0.0, -1.0, -1.0);
}

// Returns float4(value, d/dx, d/dy, d/dz) of 3D gradient noise in one pass:
inline float4 OreNoise3DGrad(float3 p)
{
	const int3 i = int3(floor(p));
	const float3 f = p - float3(i);
	const float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	const float3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);

	const float3 g000 = OreGradVec(OreHash3(i + int3(0, 0, 0)));
	const float3 g100 = OreGradVec(OreHash3(i + int3(1, 0, 0)));
	const float3 g010 = OreGradVec(OreHash3(i + int3(0, 1, 0)));
	const float3 g110 = OreGradVec(OreHash3(i + int3(1, 1, 0)));
	const float3 g001 = OreGradVec(OreHash3(i + int3(0, 0, 1)));
	const float3 g101 = OreGradVec(OreHash3(i + int3(1, 0, 1)));
	const float3 g011 = OreGradVec(OreHash3(i + int3(0, 1, 1)));
	const float3 g111 = OreGradVec(OreHash3(i + int3(1, 1, 1)));

	const float c000 = dot(g000, f - float3(0, 0, 0));
	const float c100 = dot(g100, f - float3(1, 0, 0));
	const float c010 = dot(g010, f - float3(0, 1, 0));
	const float c110 = dot(g110, f - float3(1, 1, 0));
	const float c001 = dot(g001, f - float3(0, 0, 1));
	const float c101 = dot(g101, f - float3(1, 0, 1));
	const float c011 = dot(g011, f - float3(0, 1, 1));
	const float c111 = dot(g111, f - float3(1, 1, 1));

	const float k0 = c000;
	const float k1 = c100 - c000;
	const float k2 = c010 - c000;
	const float k3 = c001 - c000;
	const float k4 = c000 - c100 - c010 + c110;
	const float k5 = c000 - c010 - c001 + c011;
	const float k6 = c000 - c100 - c001 + c101;
	const float k7 = -c000 + c100 + c010 - c110 + c001 - c101 - c011 + c111;

	const float val = k0 + k1 * u.x + k2 * u.y + k3 * u.z
		+ k4 * u.x * u.y + k5 * u.y * u.z + k6 * u.z * u.x + k7 * u.x * u.y * u.z;
	const float3 g_interp = lerp(
		lerp(lerp(g000, g100, u.x), lerp(g010, g110, u.x), u.y),
		lerp(lerp(g001, g101, u.x), lerp(g011, g111, u.x), u.y),
		u.z
	);
	const float3 dval = g_interp + du * float3(
		k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z,
		k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x,
		k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y
	);
	return float4(val, dval);
}

// Sparse 3D crystal glints inside ore veins, flashing with view direction and time:
inline half OreSparkle(float3 P, float3 V, float seed)
{
	const float3 grid = P * 115.0 + seed * 3.7;
	const float3 cell = floor(grid);
	const float3 f = frac(grid);
	const uint3 uc = asuint(int3(cell));
	const uint h = OreWangHash(uc.x * 0x8da6b343u ^ uc.y * 0xd8163841u ^ uc.z * 0xcb1ab31fu ^ uint(seed * 100.0));
	const float r0 = float(h & 0xFFFFu) / 65535.0;
	if (r0 < 0.935)
		return 0;
	const float r1 = float((h >> 16u) & 0xFFu) / 255.0;
	const float r2 = float((h >> 24u) & 0xFFu) / 255.0;
	const float3 pt = float3(0.25 + 0.5 * r1, 0.25 + 0.5 * r2, 0.25 + 0.5 * frac(r0 * 19.3));
	const float spot = smoothstep(0.26, 0.04, length(f - pt));
	const float3 axis = normalize(frac(r0 * float3(13.17, 71.31, 37.73)) * 2.0 - 1.0 + 0.001);
	const float wave = saturate(sin(dot(V, axis) * 55.0 + r0 * 44.0 + GetTime() * (1.5 + r1 * 2.0)));
	return wave > 0.0 ? (half)(spot * pow(wave, 26.0)) : 0;
}

// Orthonormal 3x3 crystal orientation matrix from integer hash:
inline float3x3 OreGemRotMatrix(uint h)
{
	const float a = float(h & 0xFFu) * (6.2831853 / 255.0);
	const float b = float((h >> 8u) & 0xFFu) * (6.2831853 / 255.0);
	const float c = float((h >> 16u) & 0xFFu) * (6.2831853 / 255.0);
	float sa, ca, sb, cb, sc, cc;
	sincos(a, sa, ca);
	sincos(b, sb, cb);
	sincos(c, sc, cc);
	return float3x3(
		ca * cc - sa * sb * sc, -sa * cb, ca * sc + sa * sb * cc,
		sa * cc + ca * sb * sc,  ca * cb, sa * sc - ca * sb * cc,
		-cb * sc,                sb,      cb * cc
	);
}

inline uint OreMaskPack4(uint grp)
{
	if (grp < 6u)
	{
		if (grp == 0u) return 0x04030201u;
		if (grp == 1u) return 0x08070605u;
		if (grp == 2u) return 0x0c0b0a09u;
		if (grp == 3u) return 0x100f0e0du;
		if (grp == 4u) return 0x201a1812u;
		return 0x30292821u;
	}
	if (grp == 6u)  return 0x44424038u;
	if (grp == 7u)  return 0x60525046u;
	if (grp == 8u)  return 0x84818070u;
	if (grp == 9u)  return 0xa1a09085u;
	if (grp == 10u) return 0xd0c4c0b0u;
	return 0x0000f0e0u;
}

// Decodes exact 2D distance in meters (0.0 .. 0.25m) to the nearest coplanar non-matching ore deposit boundary:
inline float DecodeOreDepositEdgeDist(float ore_edge_raw, float2 uv0_pre_pom, float2 tex_mul)
{
	const uint code = uint(round(saturate(ore_edge_raw) * 255.0));
	if (code >= 184u)
		return 0.25;
	const uint state46 = code >> 2u;
	const uint mask8 = (OreMaskPack4(state46 >> 2u) >> ((state46 & 3u) * 8u)) & 0xFFu;
	const float px = float(code & 1u);
	const float py = float((code >> 1u) & 1u);
	const float2 uv_blk = uv0_pre_pom * (4.0 / max(abs(tex_mul), 1e-4));
	const float fx = saturate(uv_blk.x - (2.0 * floor((uv_blk.x - px + 0.5) * 0.5) + px));
	const float fy = saturate(uv_blk.y - (2.0 * floor((uv_blk.y - py + 0.5) * 0.5) + py));
	const float cx = 1.0 - fx;
	const float cy = 1.0 - fy;
	float d = 0.5;
	if (mask8 & 1u)   d = min(d, fx);
	if (mask8 & 2u)   d = min(d, cx);
	if (mask8 & 4u)   d = min(d, fy);
	if (mask8 & 8u)   d = min(d, cy);
	if ((mask8 & 5u) == 5u)   d = min(d, fx * fy * rsqrt(fx * fx + fy * fy + 1e-8) * 1.08);
	if ((mask8 & 6u) == 6u)   d = min(d, cx * fy * rsqrt(cx * cx + fy * fy + 1e-8) * 1.08);
	if ((mask8 & 9u) == 9u)   d = min(d, fx * cy * rsqrt(fx * fx + cy * cy + 1e-8) * 1.08);
	if ((mask8 & 10u) == 10u) d = min(d, cx * cy * rsqrt(cx * cx + cy * cy + 1e-8) * 1.08);
	if (mask8 & 16u)  d = min(d, length(float2(fx, fy)));
	if (mask8 & 32u)  d = min(d, length(float2(cx, fy)));
	if (mask8 & 64u)  d = min(d, length(float2(fx, cy)));
	if (mask8 & 128u) d = min(d, length(float2(cx, cy)));
	return d * 0.5;
}

inline float EvalOreDepositTaper(float ore_edge_raw, float2 uv, float2 tex_mul, float3 P_world, float ore_seed, out float out_deposit_fade)
{
	const float d = DecodeOreDepositEdgeDist(ore_edge_raw, uv, tex_mul);
	const float n = OreNoise3D(P_world * 4.2 + float3(ore_seed * 1.7, ore_seed * 3.1, ore_seed * 2.3));
	const float eff = d + n * 0.022 * saturate((d - 0.012) * 14.0);
	out_deposit_fade = smoothstep(0.004, 0.085, d);
	return smoothstep(0.018, 0.145, eff);
}

inline void OreGemHouseholderAxesTabular(uint h, float3 N_grid, out float3 v1, out float3 v2)
{
	const uint hb = OreWangHash(h ^ 0x6c8e9cf5u);
	// Tilt crystal {001} axis ~15-50 degrees around face normal N_grid so square Autunite plates catch varied light & specular glints:
	const float3 jitter = float3(
		float(h & 0xFFu) * (2.0 / 255.0) - 1.0,
		float((h >> 8u) & 0xFFu) * (2.0 / 255.0) - 1.0,
		float((h >> 16u) & 0xFFu) * (2.0 / 255.0) - 1.0
	);
	const float3 axis = normalize(N_grid + jitter * 0.94);
	const float3 target_y = float3(0.0, axis.y >= 0.0 ? -1.0 : 1.0, 0.0);
	const float3 u1 = axis - target_y;
	v1 = u1 * rsqrt(max(dot(u1, u1), 1e-8));
	// Uniform 0..360 deg twist in local XZ plane rotates the square/rectangular plate silhouette without tilting local Y:
	const float2 u2_xz = float2(
		float(hb & 0xFFu) * (2.0 / 255.0) - 1.0 + 0.0037,
		float((hb >> 8u) & 0xFFu) * (2.0 / 255.0) - 1.0 - 0.0023
	);
	const float2 v2_xz = u2_xz * rsqrt(dot(u2_xz, u2_xz));
	v2 = float3(v2_xz.x, 0.0, v2_xz.y);
}

// Zero-trig double-Householder SO(3) crystal rotation (no sincos, no 3x3 matrix inside loop):
inline void OreGemHouseholderAxes(uint h, out float3 v1, out float3 v2)
{
	const uint hb = OreWangHash(h ^ 0x6c8e9cf5u);
	const float3 u1 = float3(
		float(h & 0xFFu) * (2.0 / 255.0) - 1.0 + 0.0031,
		float((h >> 8u) & 0xFFu) * (2.0 / 255.0) - 1.0 - 0.0017,
		float((h >> 16u) & 0xFFu) * (2.0 / 255.0) - 1.0 + 0.0023
	);
	const float3 u2 = float3(
		float(hb & 0xFFu) * (2.0 / 255.0) - 1.0 - 0.0029,
		float((hb >> 8u) & 0xFFu) * (2.0 / 255.0) - 1.0 + 0.0019,
		float((hb >> 16u) & 0xFFu) * (2.0 / 255.0) - 1.0 - 0.0013
	);
	v1 = u1 * rsqrt(dot(u1, u1));
	v2 = u2 * rsqrt(dot(u2, u2));
}

inline float3 OreGemRotFwd(float3 x, float3 v1, float3 v2)
{
	x -= (2.0 * dot(v1, x)) * v1;
	x -= (2.0 * dot(v2, x)) * v2;
	return x;
}

inline float3 OreGemRotInv(float3 x, float3 v1, float3 v2)
{
	x -= (2.0 * dot(v2, x)) * v2;
	x -= (2.0 * dot(v1, x)) * v1;
	return x;
}

inline float3 OreGemSlabDir(uint id)
{
	if (id == 0u) return float3( 1.0,  1.0,  1.0);
	if (id == 1u) return float3(-1.0,  1.0,  1.0);
	if (id == 2u) return float3( 1.0, -1.0,  1.0);
	if (id == 3u) return float3( 1.0,  1.0, -1.0);
	if (id == 4u) return float3( 1.0,  0.0,  0.0);
	if (id == 5u) return float3( 0.0,  1.0,  0.0);
	return float3(0.0, 0.0, 1.0);
}

// Ultra-fast single-loop 3D polyhedral slab ray-tracer (supports sharp {111} octahedral gems and stepped square-tabular Autunite books):
//	zero sincos, zero inner loops, and minimal scalar loop state for instant Vulkan/DX12 driver PSO compilation
inline void EvalOreGemRay(
	float3 p_surf,
	float3 p_mid,
	float3 D_grid,
	float3 N_grid,
	float t_rock,
	float layer_scale,
	float pres_thresh,
	float ore_taper,
	bool is_tabular,
	uint seed_tag,
	out float best_t,
	out float best_ridge,
	out float best_thick,
	out float best_sock,
	out float3 out_sock_dir_grid,
	out float3 out_N_grid,
	out float3 out_Npav_grid,
	out float3 out_q_loc,
	out uint out_rot_hash,
	out uint out_hit_meta
)
{
	best_t = 1e6;
	best_ridge = 0.0;
	best_thick = 0.0;
	best_sock = 0.0;
	out_sock_dir_grid = 0;
	out_N_grid = N_grid;
	out_Npav_grid = -N_grid;
	out_q_loc = 0;
	out_rot_hash = 1u;
	out_hit_meta = 0u;

	const float eff_thresh = lerp(1.02, pres_thresh, ore_taper);
	const float z_max = is_tabular ? 0.028 : 0.023;
	const float d_len2 = max(dot(D_grid, D_grid), 1e-6);
	const float3 p_rock = p_surf + D_grid * t_rock;
	const int3 base = int3(floor(p_mid - 0.5));

	uint hit_h2 = 0u;
	uint hit_pack = 0xFFFFFFFFu;
	float hit_rad = 0.1;
	float second_t = 1e6;

	[loop]
	for (uint ci = 0u; ci < 8u; ++ci)
	{
		const int3 cid = base + int3(int(ci & 1u), int((ci >> 1u) & 1u), int(ci >> 2u));
		const uint h = OreWangHash(OreHash3(cid) ^ seed_tag);
		const float pres = float(h & 0xFFFFu) * (1.0 / 65535.0);
		if (pres >= eff_thresh)
		{
			const uint h2 = OreWangHash(h ^ 0x9e3779b9u);
			const float j_min = is_tabular ? 0.27 : 0.18;
			const float j_span = is_tabular ? 0.46 : 0.64;
			float3 ctr = float3(cid) + float3(
				j_min + j_span * (float(h2 & 0xFFu) * (1.0 / 255.0)),
				j_min + j_span * (float((h2 >> 8u) & 0xFFu) * (1.0 / 255.0)),
				j_min + j_span * (float((h2 >> 16u) & 0xFFu) * (1.0 / 255.0))
			);

			float z_ctr = dot(p_surf - ctr, N_grid) / layer_scale;
			const float3 ctr_vein = ctr;
			if (is_tabular && z_ctr > -0.014 && z_ctr < 0.036)
			{
				const float z_pulled = 0.0055 + 0.0095 * saturate((z_ctr + 0.014) * (1.0 / 0.050));
				ctr += N_grid * ((z_ctr - z_pulled) * layer_scale);
				z_ctr = z_pulled;
			}
			if (z_ctr > 0.0015 && z_ctr < z_max)
			{
				const float taper = is_tabular
					? 1.0
					: (saturate((z_ctr - 0.0015) * (1.0 / 0.0025)) * saturate((z_max - z_ctr) * (1.0 / 0.0045)));
				const float size_t = (pres - eff_thresh) / max(1.0 - eff_thresh, 1e-4);
				float rad;
				if (is_tabular)
				{
					const float p_lobe = 0.52
						+ 0.92 * OreNoise3D(ctr_vein * 0.24 + float3(3.1, 7.4, 2.2))
						+ 0.34 * OreNoise3D(ctr_vein * 0.53 - float3(6.2, 1.8, 4.9));
					const float p_frac = saturate(1.0 - abs(OreNoise3D(ctr_vein * 0.29 + float3(8.5, 2.3, 5.7))) * 2.65)
						* saturate(0.42 + 0.95 * OreNoise3D(ctr_vein * 0.20 - float3(1.9, 5.4, 7.8)));
					const float pocket_t = saturate((max(p_lobe, p_frac * 0.90) - 0.62) * (1.0 / 0.28));
					rad = (pocket_t > 0.0)
						? ((0.33 + 0.18 * (0.35 * size_t + 0.65 * pocket_t)) * saturate(0.45 + pocket_t * 1.55) * ore_taper)
						: 0.0;
				}
				else
				{
					rad = (0.145 + 0.195 * (size_t * size_t)) * taper * ore_taper;
				}

				if (rad > 0.015)
				{
					const float dist_rock = length(p_rock - ctr);
					const float sock_rad = is_tabular ? (rad * 0.74) : (rad * 0.85);
					const float sock_span = is_tabular ? (rad * 0.34) : (rad * 0.60);
					const float sock_w = saturate(1.0 - (dist_rock - sock_rad) / max(sock_span, 1e-4));
					if (sock_w > best_sock)
					{
						best_sock = sock_w;
						out_sock_dir_grid = (ctr - p_rock) / max(dist_rock, 1e-4);
					}

					const float3 v_to_c = ctr - p_surf;
					const float t_closest = dot(v_to_c, D_grid) / d_len2;
					const float3 closest_vec = (p_surf + D_grid * t_closest) - ctr;
					const float rad_bound = rad * 1.65;
					if (dot(closest_vec, closest_vec) < rad_bound * rad_bound)
					{
						float3 rv1, rv2;
						if (is_tabular)
						{
							OreGemHouseholderAxesTabular(OreWangHash(h2 ^ 0x27d4eb2du), N_grid, rv1, rv2);
						}
						else
						{
							OreGemHouseholderAxes(OreWangHash(h2 ^ 0x27d4eb2du), rv1, rv2);
						}
						const uint ht = OreWangHash(h2 ^ 0x85ebca6bu);
						const float rx = float(ht & 0xFFu) * (1.0 / 255.0);
						const float ry = float((ht >> 8u) & 0xFFu) * (1.0 / 255.0);
						const float rz = float((ht >> 16u) & 0xFFu) * (1.0 / 255.0);
						const float rw = float((ht >> 24u) & 0xFFu) * (1.0 / 255.0);

						const float3 stretch = is_tabular
							? float3(0.86 + 0.28 * rx, 1.95 + 0.75 * ry, 0.86 + 0.28 * rz)
							: float3(0.82 + 0.36 * rx, 0.82 + 0.36 * ry, 0.78 + 0.42 * rz);
						const float r_oct = is_tabular ? (rad * (2.14 + 0.22 * rw)) : (rad * 1.7320508);
						const float3 r3_cub = is_tabular
							? (float3(0.92, 0.74, 0.92) * rad)
							: ((1.38 + 0.28 * rw) * rad).xxx;

						const float3 o_s = OreGemRotFwd(p_surf - ctr, rv1, rv2) * stretch;
						const float3 d_s = OreGemRotFwd(D_grid, rv1, rv2) * stretch;

						const float4 o4 = float4(o_s.x + o_s.y + o_s.z, -o_s.x + o_s.y + o_s.z, o_s.x - o_s.y + o_s.z, o_s.x + o_s.y - o_s.z);
						const float4 d4 = float4(d_s.x + d_s.y + d_s.z, -d_s.x + d_s.y + d_s.z, d_s.x - d_s.y + d_s.z, d_s.x + d_s.y - d_s.z);
						const float4 sgn_d4 = float4(d4.x >= 0.0 ? 1.0 : -1.0, d4.y >= 0.0 ? 1.0 : -1.0, d4.z >= 0.0 ? 1.0 : -1.0, d4.w >= 0.0 ? 1.0 : -1.0);
						const float4 inv_d4 = sgn_d4 / max(abs(d4), 1e-5);
						const float4 ta4 = (-r_oct - o4) * inv_d4;
						const float4 tb4 = ( r_oct - o4) * inv_d4;
						const float4 ten4 = min(ta4, tb4);
						const float4 tex4 = max(ta4, tb4);

						const float3 sgn_d3 = float3(d_s.x >= 0.0 ? 1.0 : -1.0, d_s.y >= 0.0 ? 1.0 : -1.0, d_s.z >= 0.0 ? 1.0 : -1.0);
						const float3 inv_d3 = sgn_d3 / max(abs(d_s), 1e-5);
						const float3 ta3 = (-r3_cub - o_s) * inv_d3;
						const float3 tb3 = ( r3_cub - o_s) * inv_d3;
						const float3 ten3 = min(ta3, tb3);
						const float3 tex3 = max(ta3, tb3);

						float t_enter = ten4.x;
						float t_enter2 = -1e6;
						uint id_en = 0u;
						if (ten4.y > t_enter) { t_enter2 = t_enter; t_enter = ten4.y; id_en = 1u; } else { t_enter2 = ten4.y; }
						if (ten4.z > t_enter) { t_enter2 = t_enter; t_enter = ten4.z; id_en = 2u; } else if (ten4.z > t_enter2) { t_enter2 = ten4.z; }
						if (ten4.w > t_enter) { t_enter2 = t_enter; t_enter = ten4.w; id_en = 3u; } else if (ten4.w > t_enter2) { t_enter2 = ten4.w; }
						if (ten3.x > t_enter) { t_enter2 = t_enter; t_enter = ten3.x; id_en = 4u; } else if (ten3.x > t_enter2) { t_enter2 = ten3.x; }
						if (ten3.y > t_enter) { t_enter2 = t_enter; t_enter = ten3.y; id_en = 5u; } else if (ten3.y > t_enter2) { t_enter2 = ten3.y; }
						if (ten3.z > t_enter) { t_enter2 = t_enter; t_enter = ten3.z; id_en = 6u; } else if (ten3.z > t_enter2) { t_enter2 = ten3.z; }

						float t_exit = tex4.x;
						uint id_ex = 0u;
						if (tex4.y < t_exit) { t_exit = tex4.y; id_ex = 1u; }
						if (tex4.z < t_exit) { t_exit = tex4.z; id_ex = 2u; }
						if (tex4.w < t_exit) { t_exit = tex4.w; id_ex = 3u; }
						if (tex3.x < t_exit) { t_exit = tex3.x; id_ex = 4u; }
						if (tex3.y < t_exit) { t_exit = tex3.y; id_ex = 5u; }
						if (tex3.z < t_exit) { t_exit = tex3.z; id_ex = 6u; }

						uint tier2_flag = 0u;
						if (is_tabular)
						{
							// Interlocking 45-deg rotated & independently tilted partner Autunite square plate filling pocket gaps:
							const float2 tilt_b = float2(rx - 0.5, rz - 0.5) * 0.56;
							const float3 off_b = float3((rw >= 0.5 ? 0.34 : -0.34), (ry - 0.5) * 0.26, (ry >= 0.5 ? 0.30 : -0.30)) * rad;
							const float3 o_b = float3((o_s.x + o_s.z) * 0.70710678, o_s.y + dot(o_s.xz, tilt_b), (o_s.x - o_s.z) * 0.70710678) - off_b;
							const float3 d_b = float3((d_s.x + d_s.z) * 0.70710678, d_s.y + dot(d_s.xz, tilt_b), (d_s.x - d_s.z) * 0.70710678);
							const float3 sgn_db = float3(d_b.x >= 0.0 ? 1.0 : -1.0, d_b.y >= 0.0 ? 1.0 : -1.0, d_b.z >= 0.0 ? 1.0 : -1.0);
							const float3 inv_db = sgn_db / max(abs(d_b), 1e-5);
							const float3 r3_b = float3(0.76, 0.72, 0.72) * rad;
							const float3 ta3_b = (-r3_b - o_b) * inv_db;
							const float3 tb3_b = ( r3_b - o_b) * inv_db;
							const float3 ten3_b = min(ta3_b, tb3_b);
							const float3 tex3_b = max(ta3_b, tb3_b);
							float ten_b = ten3_b.x;
							float ten2_b = -1e6;
							uint id_en_b = 4u;
							if (ten3_b.y > ten_b) { ten2_b = ten_b; ten_b = ten3_b.y; id_en_b = 5u; } else { ten2_b = ten3_b.y; }
							if (ten3_b.z > ten_b) { ten2_b = ten_b; ten_b = ten3_b.z; id_en_b = 6u; } else if (ten3_b.z > ten2_b) { ten2_b = ten3_b.z; }
							const float tex_b = min(tex3_b.x, min(tex3_b.y, tex3_b.z));
							const bool hit1 = (t_enter + 0.0008 < t_exit && t_enter < t_rock);
							const bool hit2 = (ten_b + 0.0008 < tex_b && ten_b < t_rock);
							if (hit1 && hit2)
							{
								second_t = min(second_t, max(t_enter, ten_b));
							}
							if (hit2 && (!hit1 || ten_b < t_enter))
							{
								t_enter = ten_b;
								t_enter2 = ten2_b;
								t_exit = tex_b;
								id_en = id_en_b;
								tier2_flag = 1u << 11u;
							}
						}

						if (t_enter + 0.0008 < t_exit && t_enter < t_rock)
						{
							if (t_enter < best_t)
							{
								second_t = min(second_t, best_t);
								const float edge_dt = (t_enter - t_enter2) * layer_scale / max(rad, 1e-4);
								const float thick_norm = (t_exit - t_enter) * layer_scale / max(rad, 1e-4);
								const float ridge = max(saturate(1.0 - edge_dt * (1.0 / 0.13)), saturate(1.0 - thick_norm * (1.0 / 0.18)) * 0.55);
								best_t = t_enter;
								best_ridge = ridge;
								best_thick = saturate(thick_norm * 0.65);
								hit_h2 = h2;
								hit_rad = rad;
								hit_pack = ci | (id_en << 3u) | (id_ex << 7u) | tier2_flag;
							}
							else
							{
								second_t = min(second_t, t_enter);
							}
						}
					}
				}
			}
		}
	}

	if (hit_pack != 0xFFFFFFFFu)
	{
		if (second_t < 1e5)
		{
			const float overlap_gap = (second_t - best_t);
			best_ridge = max(best_ridge, saturate(1.0 - overlap_gap * (1.0 / 0.0014)) * 0.75);
			best_thick *= lerp(0.18, 1.0, saturate(overlap_gap * (1.0 / 0.0040)));
		}
		const uint ci = hit_pack & 7u;
		const uint id_en = (hit_pack >> 3u) & 15u;
		const uint id_ex = (hit_pack >> 7u) & 15u;
		const uint is_tier2 = (hit_pack >> 11u) & 1u;
		const int3 cid = base + int3(int(ci & 1u), int((ci >> 1u) & 1u), int(ci >> 2u));
		const float j_min = is_tabular ? 0.27 : 0.18;
		const float j_span = is_tabular ? 0.46 : 0.64;
		float3 ctr = float3(cid) + float3(
			j_min + j_span * (float(hit_h2 & 0xFFu) * (1.0 / 255.0)),
			j_min + j_span * (float((hit_h2 >> 8u) & 0xFFu) * (1.0 / 255.0)),
			j_min + j_span * (float((hit_h2 >> 16u) & 0xFFu) * (1.0 / 255.0))
		);
		if (is_tabular)
		{
			const float z_ctr_h = dot(p_surf - ctr, N_grid) / layer_scale;
			const float z_pulled_h = 0.0055 + 0.0095 * saturate((z_ctr_h + 0.014) * (1.0 / 0.050));
			ctr += N_grid * ((z_ctr_h - z_pulled_h) * layer_scale);
		}
		out_rot_hash = OreWangHash(hit_h2 ^ 0x27d4eb2du);
		float3 rv1, rv2;
		if (is_tabular)
		{
			OreGemHouseholderAxesTabular(out_rot_hash, N_grid, rv1, rv2);
		}
		else
		{
			OreGemHouseholderAxes(out_rot_hash, rv1, rv2);
		}
		const uint ht = OreWangHash(hit_h2 ^ 0x85ebca6bu);
		const float rx = float(ht & 0xFFu) * (1.0 / 255.0);
		const float ry = float((ht >> 8u) & 0xFFu) * (1.0 / 255.0);
		const float rz = float((ht >> 16u) & 0xFFu) * (1.0 / 255.0);
		const float rw = float((ht >> 24u) & 0xFFu) * (1.0 / 255.0);
		const float3 stretch = is_tabular
			? float3(0.86 + 0.28 * rx, 1.95 + 0.75 * ry, 0.86 + 0.28 * rz)
			: float3(0.82 + 0.36 * rx, 0.82 + 0.36 * ry, 0.78 + 0.42 * rz);
		const float3 o_loc = OreGemRotFwd(p_surf - ctr, rv1, rv2);
		const float3 d_loc = OreGemRotFwd(D_grid, rv1, rv2);
		const float3 d_s = d_loc * stretch;

		float3 dir_en = OreGemSlabDir(id_en);
		const float3 dir_ex = OreGemSlabDir(id_ex);
		if (is_tabular && is_tier2 != 0u)
		{
			const float2 tilt_b = float2(rx - 0.5, rz - 0.5) * 0.56;
			dir_en = float3((dir_en.x + dir_en.z) * 0.70710678 + tilt_b.x * dir_en.y, dir_en.y, (dir_en.x - dir_en.z) * 0.70710678 + tilt_b.y * dir_en.y);
		}
		const float sign_en = dot(dir_en, d_s) < 0.0 ? 1.0 : -1.0;
		const float sign_ex = dot(dir_ex, d_s) >= 0.0 ? 1.0 : -1.0;

		out_N_grid = normalize(OreGemRotInv(dir_en * stretch * sign_en, rv1, rv2));
		out_Npav_grid = normalize(OreGemRotInv(dir_ex * stretch * sign_ex, rv1, rv2));
		float3 q_hit = (o_loc + d_loc * best_t) / max(hit_rad, 1e-4);
		if (is_tabular && is_tier2 != 0u)
		{
			const float2 tilt_b = float2(rx - 0.5, rz - 0.5) * 0.56;
			const float3 off_b = float3((rw >= 0.5 ? 0.34 : -0.34), (ry - 0.5) * 0.26, (ry >= 0.5 ? 0.30 : -0.30));
			const float3 q_s = q_hit * stretch;
			const float3 q_b = float3((q_s.x + q_s.z) * 0.70710678, q_s.y + dot(q_s.xz, tilt_b), (q_s.x - q_s.z) * 0.70710678) - off_b;
			q_hit = q_b * float3(1.0 / 0.76, 1.0 / 0.72, 1.0 / 0.72);
		}
		else if (is_tabular)
		{
			q_hit *= stretch * float3(1.0 / 0.92, 1.0 / 0.74, 1.0 / 0.92);
		}
		out_q_loc = q_hit;
		out_hit_meta = (hit_h2 & ~1u) | is_tier2;
	}
}

// 3D pinpoint gem glitter locked onto the ray-traced 3D crystal surface (flashes with head/eye angle and shimmers gently):
inline half3 EvalOreGemGlitter(float3 P_hit, float3 V, float seed)
{
	const float3 grid = P_hit * 290.0 + seed * 4.3;
	const int3 cell = int3(floor(grid));
	const float3 f = grid - float3(cell);
	const uint h = OreWangHash(OreHash3(cell) ^ uint(seed * 137.0));
	const float r0 = float(h & 0xFFFFu) * (1.0 / 65535.0);
	if (r0 < 0.44)
		return 0;
	const float r1 = float((h >> 16u) & 0xFFu) * (1.0 / 255.0);
	const float r2 = float((h >> 24u) & 0xFFu) * (1.0 / 255.0);
	const float3 pt = float3(0.24 + 0.52 * r1, 0.24 + 0.52 * r2, 0.24 + 0.52 * frac(r0 * 19.3));
	const float spot = smoothstep(0.38, 0.05, length(f - pt));
	if (spot <= 0.0)
		return 0;
	const float3 axis = normalize(frac(r0 * float3(13.17, 71.31, 37.73)) * 2.0 - 1.0 + 0.001);
	const float phase = dot(V, axis) * 64.0 + r0 * 44.0 + GetTime() * (1.2 + r1 * 1.8);
	const float wR = saturate(sin(phase - 0.16));
	const float wG = saturate(sin(phase));
	const float wB = saturate(sin(phase + 0.16));
	const float3 flash = float3(
		wR > 0.0 ? pow(wR, 26.0) : 0.0,
		wG > 0.0 ? pow(wG, 26.0) : 0.0,
		wB > 0.0 ? pow(wB, 26.0) : 0.0
	);
	return (half3)(flash * (spot * 3.1));
}

// Single-channel internal pavilion double-bounce TIR + caustic brilliance:
inline float EvalOreGemFireChannel(float3 Vin, float3 Npav1, float3 Npav2, float3x3 R_w2c, float3 L_sun)
{
	const float3 R1 = reflect(Vin, Npav1);
	const float cos_inc = abs(dot(Vin, Npav1));
	const float tir = clamp((0.88 - cos_inc) * (1.0 / 0.14), 0.03, 1.0);
	const float3 R2 = reflect(R1, Npav2);

	const float d_sun = saturate(dot(R2, L_sun));
	const float sun_lobe = d_sun > 0.0 ? pow(d_sun, 46.0) * 7.2 : 0.0;

	const float3 R2_loc = mul(R_w2c, R2);
	const float3 R1_loc = mul(R_w2c, R1);
	const float cw1 = saturate(cos(R2_loc.x * 4.2 + R2_loc.y * 3.7 - R2_loc.z * 4.5));
	const float cw2 = saturate(cos(R1_loc.y * 4.6 - R1_loc.z * 3.9 + R1_loc.x * 3.3));
	const float c1 = cw1 > 0.0 ? pow(cw1, 18.0) * 4.8 : 0.0;
	const float c2 = cw2 > 0.0 ? pow(cw2, 20.0) * 3.5 : 0.0;

	const float up = saturate(R2.y * 0.5 + 0.5);
	const float sky_dome = up > 0.0 ? pow(up, 3.5) * 0.20 : 0.0;
	return tir * (sun_lobe + c1 + c2 + sky_dome);
}

// Internal crystal pavilion sub-facet refraction, corner-cube TIR, and RGB Cauchy dispersion (zero loops):
inline half4 EvalOreGemInternalFire(float3 V, float3 N_crown, float3 Npav_exit, float3 q_loc, float hm, float3x3 R_w2c, float3 L_sun)
{
	const float3 I = -V;
	const float3 Vin_R = normalize(refract(I, N_crown, 1.0 / 2.26));
	const float3 Vin_G = normalize(refract(I, N_crown, 1.0 / 2.42));
	const float3 Vin_B = normalize(refract(I, N_crown, 1.0 / 2.62));

	// Offset internal cleavage origin slightly from crystal center so raw crystals show natural asymmetric triangular facets:
	const float3 q_pav = (q_loc + float3(0.29, -0.18, 0.23)) * 1.32 + mul(R_w2c, Vin_G) * (0.62 + 0.48 * hm);
	const float3 sg = float3(q_pav.x >= 0.0 ? 1.0 : -1.0, q_pav.y >= 0.0 ? 1.0 : -1.0, q_pav.z >= 0.0 ? 1.0 : -1.0);
	const float3 a = abs(q_pav);

	float v1 = (a.x + a.y + a.z) * 0.57735027;
	float3 n1 = sg * 0.57735027;

	float min_a = a.x;
	float3 sg_flip = float3(-sg.x, sg.y, sg.z);
	if (a.y < min_a) { min_a = a.y; sg_flip = float3(sg.x, -sg.y, sg.z); }
	if (a.z < min_a) { min_a = a.z; sg_flip = float3(sg.x, sg.y, -sg.z); }
	float v2 = (a.x + a.y + a.z - 2.0 * min_a) * 0.57735027;
	float3 n2 = sg_flip * 0.57735027;

	const float v_dxy = (a.x + a.y) * (0.70710678 * 0.98);
	const float3 n_dxy = float3(sg.x, sg.y, 0.0) * 0.70710678;
	if (v_dxy > v1) { v2 = v1; n2 = n1; v1 = v_dxy; n1 = n_dxy; }
	else if (v_dxy > v2) { v2 = v_dxy; n2 = n_dxy; }

	const float v_dyz = (a.y + a.z) * (0.70710678 * 0.98);
	const float3 n_dyz = float3(0.0, sg.y, sg.z) * 0.70710678;
	if (v_dyz > v1) { v2 = v1; n2 = n1; v1 = v_dyz; n1 = n_dyz; }
	else if (v_dyz > v2) { v2 = v_dyz; n2 = n_dyz; }

	const float v_dzx = (a.z + a.x) * (0.70710678 * 0.98);
	const float3 n_dzx = float3(sg.x, 0.0, sg.z) * 0.70710678;
	if (v_dzx > v1) { v2 = v1; n2 = n1; v1 = v_dzx; n1 = n_dzx; }
	else if (v_dzx > v2) { v2 = v_dzx; n2 = n_dzx; }

	const float3 Npav1 = Npav_exit;
	const float3 Npav2 = mul(transpose(R_w2c), n1);
	const float int_seam = saturate(1.0 - (v1 - v2) * (1.0 / 0.042));

	const float fR = EvalOreGemFireChannel(Vin_R, Npav1, Npav2, R_w2c, L_sun);
	const float fG = EvalOreGemFireChannel(Vin_G, Npav1, Npav2, R_w2c, L_sun);
	const float fB = EvalOreGemFireChannel(Vin_B, Npav1, Npav2, R_w2c, L_sun);
	return half4((half)fR, (half)fG, (half)fB, (half)int_seam);
}

#if defined(__PSSL__) && defined(PREPASS) && !defined(DEPTHONLY)
#pragma PSSL_target_output_format (target 0 FMT_32_R)
#endif // __PSSL__ && PREPASS

#ifdef DISABLE_ALPHATEST
#define APPEND_COVERAGE_OUTPUT
#else
#define APPEND_COVERAGE_OUTPUT , out uint coverage : SV_Coverage
#endif // DISABLE_ALPHATEST

// The procedural ore veins over host rock (MaterialComponent::ORE_OVERLAY) are only compiled into the ore variants of the
//	opaque PBR shaders (SHADERTYPE_PBR_ORE, SHADERTYPE_PBR_ORE_PARALLAXOCCLUSIONMAPPING): they are by far the largest part of
//	this shader, and in every other variant they made it slow to compile and heavy in registers for all objects.
#if defined(ORE_OVERLAY) && !defined(PREPASS) && !defined(WATER) && !defined(TRANSPARENT) && !defined(ENVMAPRENDERING) && !defined(SHEEN) && !defined(CLEARCOAT) && !defined(ANISOTROPIC) && !defined(CARTOON) && !defined(TERRAINBLENDED) && !defined(PLANARREFLECTION) && !defined(INTERIORMAPPING) && !defined(UNLIT) && defined(OBJECTSHADER_USE_UVSETS) && defined(OBJECTSHADER_USE_TANGENT)
#define OBJECTSHADER_ORE_OVERLAY
#endif

#ifdef EARLY_DEPTH_STENCIL
[earlydepthstencil]
#endif // EARLY_DEPTH_STENCIL

// entry point:
#ifdef PREPASS
#ifdef DEPTHONLY
void main(PixelInput input APPEND_COVERAGE_OUTPUT)
#else
uint main(PixelInput input APPEND_COVERAGE_OUTPUT) : SV_Target
#endif // DEPTHONLY
#else
float4 main(PixelInput input, in bool is_frontface : SV_IsFrontFace APPEND_COVERAGE_OUTPUT) : SV_Target
#endif // PREPASS


// Pixel shader base:
{
#ifdef OBJECTSHADER_USE_CAMERAINDEX
	const uint cameraIndex = WaveReadLaneFirst(input.GetCameraIndex()); // scalarized camera index assumes that wave from two cameras will not be packed together, this simplifies camera resource indexing significantly
#else
	STEREO_VIEWID_APPLY(input.stereo_view_id);
	const uint cameraIndex = g_xCameraIndex;
#endif // OBJECTSHADER_USE_CAMERAINDEX

	ShaderCamera camera = GetCameraIndexed(cameraIndex);

	const min16uint2 pixel = input.pos.xy; // no longer pixel center!
	const float2 ScreenCoord = input.pos.xy * camera.internal_resolution_rcp; // use pixel center!
	
	Surface surface;
	surface.init();
	surface.P = input.GetPos3D();
	const ShaderCamera pattern_camera = GetCameraIndexed(input.GetCameraIndex());
	const bool pattern_ortho = pattern_camera.IsOrtho();
	// (the way from the camera; with an orthogonal camera the position itself, only for the derivatives)
	const float3 camera_offset = pattern_ortho ? surface.P : GetCameraOffset(pattern_camera, input.pos);
	const float3 pattern_P = GetWorldPatternPosition(pattern_ortho ? 0 : pattern_camera.position, camera_offset);
	surface.V = pattern_ortho ? input.GetViewVector() : -camera_offset;
	float dist = length(surface.V);
	surface.V /= dist;
	
#ifdef OBJECTSHADER_USE_UVSETS
	float4 uvsets = input.GetUVSets();
	const float2 uv0_pre_pom = uvsets.xy;
	const float2 edge_encoded = uvsets.zw; // before parallax mapping shifts the uv sets
#endif // OBJECTSHADER_USE_UVSETS

#ifdef TILEDFORWARD
	write_mipmap_feedback(push.materialIndex, ddx_coarse(uvsets), ddy_coarse(uvsets));
#endif // TILEDFORWARD

#ifdef OBJECTSHADER_USE_INSTANCEINDEX
	ShaderMeshInstance meshinstance = load_instance(input.GetInstanceIndex());
#endif // OBJECTSHADER_USE_INSTANCEINDEX

	ShaderMaterial material = GetMaterial();

#if defined(SURFACE_FRINGE) && defined(OBJECTSHADER_USE_COMMON) && defined(OBJECTSHADER_USE_UVSETS) && defined(OBJECTSHADER_USE_NORMAL) && defined(OBJECTSHADER_USE_COLOR)
	// VoxelSandbox: at a ragged border the pixel takes the material of the block next to it (SurfaceFringe). Only in the
	//	variants SHADERTYPE_PBR_FRINGE... and those of the ores (they leave the ore out there), it would cost all other surfaces a little too:
	[branch]
	if (input.fringe & SurfaceFringe::VALID)
	{
		const float3 axes = abs(input.nor);
		const uint flat_axis = axes.x > axes.y && axes.x > axes.z ? 0u : axes.y > axes.z ? 1u : 2u;
		const int face_axis = GetFaceAxis(edge_encoded); // (at a chamfer the normal is no longer that of the face)
		const bool covered = SurfaceFringe::IsCovered(input.fringe, pattern_P, face_axis > 0 ? uint(face_axis - 1) : flat_axis, dist, material.fringe_end, material.IsOreOverlay());
		// The tint of the vertices belongs to one of the two when the other has none:
		const half4 own_color = material.GetBaseColor();
		const half3 tint = (input.fringe & (covered ? SurfaceFringe::TINT_OWN : SurfaceFringe::TINT_OTHER)) ? 1 : input.color.rgb / max(own_color.rgb, 0.001h);
		const float4 own_uvsets_dx = ddx_coarse(uvsets);
		const float4 own_uvsets_dy = ddy_coarse(uvsets);
		[branch]
		if (covered)
		{
			const uint index = bindless_buffers_uint[descriptor_index(material.fringe_table)][input.fringe >> 16u];
			ShaderMaterial other = load_material(index);
			uvsets.xy = (uvsets.xy - material.texMulAdd.zw) / material.texMulAdd.xy * other.texMulAdd.xy + other.texMulAdd.zw;
			// (its textures get sharp only where someone asks for them, it may be drawn nowhere else)
#ifdef TILEDFORWARD
			write_mipmap_feedback(index, own_uvsets_dx, own_uvsets_dy);
#endif // TILEDFORWARD
			// (the rounding of the edges is that of the mesh)
			static const uint EDGE_BITS = SHADERMATERIAL_OPTION_BIT_EDGE_BEVEL | SHADERMATERIAL_OPTION_BIT_PARALLAX_EDGE_FADE;
			other.options_stencilref = (other.options_stencilref & ~EDGE_BITS) | (material.options_stencilref & EDGE_BITS);
			other.edge_bevel = material.edge_bevel;
			material = other;
		}
		input.color.rgb = material.GetBaseColor().rgb * tint;
	}
#endif // SURFACE_FRINGE && OBJECTSHADER_USE_COMMON && OBJECTSHADER_USE_UVSETS && OBJECTSHADER_USE_NORMAL && OBJECTSHADER_USE_COLOR

#if defined(TRANSPARENT) && defined(CLEARCOAT) && defined(OBJECTSHADER_USE_UVSETS)
	const float refraction_thickness = material.IsOreOverlay() ? 0 : f16tof32(material.userdata.w);
	float ice_edge_weight = 1;
	if (refraction_thickness > 0)
	{
		const float2 edge = DecodeEdgeDistance(edge_encoded);
		ice_edge_weight = smoothstep(0.01, 0.08, min(edge.x, edge.y));
	}
#endif // TRANSPARENT && CLEARCOAT && OBJECTSHADER_USE_UVSETS


#ifdef OBJECTSHADER_USE_NORMAL
#if !defined(PREPASS) && !defined(DEPTHONLY)
	// (VoxelSandbox: the cards of the blocky meadow carry a normal that leans up, like the mean of the blades of the plant
	//	drawn on them. Seen from behind only its part across the card turns over, towards the viewer as with the blades,
	//	the part up stays: lit like the plant from both sides, so the change shows no step)
	if (is_frontface == false)
	{
		const bool blocky_card = material.userdata.y == BLOCKY_CARD_MARK && asfloat(material.userdata.w) > 0;
		input.nor = blocky_card ? float3(-input.nor.x, input.nor.y, -input.nor.z) : -input.nor;
	}
#endif // !defined(PREPASS) && !defined(DEPTHONLY)
	surface.N = normalize(input.nor);
	surface.facenormal = surface.N;
#endif // OBJECTSHADER_USE_NORMAL

#if !defined(PREPASS) && !defined(DEPTHONLY) && defined(OBJECTSHADER_USE_UVSETS)
	// The leaf cards are lit with the normal of the outside of the crown, not with that of their plane. Their plane, turned
	//	towards the viewer, decides on which side a light is mirrored (BRDF_GetSpecular). The derivatives are taken where
	//	all lanes of a quad agree (the material is the same for the whole draw), a card is flat:
	[branch]
	if (material.IsThinSurface())
	{
		const float3 sheet = cross(ddx_coarse(camera_offset), ddy_coarse(camera_offset));
		if (IsLeafCard(edge_encoded) && dot(sheet, sheet) > 1e-20)
		{
			surface.sheet_normal = (half3)(normalize(sheet) * (dot(sheet, surface.V) < 0 ? -1 : 1));
		}
	}
#endif // !PREPASS && !DEPTHONLY && OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_COMMON
	surface.occlusion = input.ao_wet.x;
	surface.sky_light = input.ao_wet.x;
#endif // OBJECTSHADER_USE_COMMON

#ifdef OBJECTSHADER_USE_TANGENT
	surface.T = input.tan;
	surface.T.w = surface.T.w < 0 ? -1 : 1;
	half3 bitangent = cross(surface.T.xyz, input.nor) * surface.T.w;
	float3x3 TBN = float3x3(surface.T.xyz, bitangent, input.nor); // unnormalized TBN! http://www.mikktspace.com/
	
	surface.T.xyz = normalize(surface.T.xyz);

#ifdef PARALLAXOCCLUSIONMAPPING
	[branch]
	if (material.textures[DISPLACEMENTMAP].IsValid())
	{
		Texture2D<half4> tex = bindless_textures_half4[descriptor_index(material.textures[DISPLACEMENTMAP].texture_descriptor)];
		float2 uv = material.textures[DISPLACEMENTMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		float2 uv_dx = ddx_coarse(uv);
		float2 uv_dy = ddy_coarse(uv);

		half parallax_strength = material.GetParallaxOcclusionMapping();
		if (material.IsParallaxEdgeFade() && material.IsEdgeBevel())
		{
			// Unchamfered blocks (IsEdgeBevel) fade parallax over 12 cm from sharp 90-degree edges so the shifted
			//	texture doesn't clash across a razor edge. Chamfered blocks (!IsEdgeBevel) keep the relief of the flat
			//	face all the way across the bevel (GetFaceBasis):
			static const half PARALLAX_EDGE_FADE_DISTANCE = 0.12;
			const float2 edge_distance = DecodeEdgeDistance(edge_encoded);
			const float edge_min = min(edge_distance.x, edge_distance.y);
			parallax_strength *= smoothstep(0, 1, saturate(edge_min / PARALLAX_EDGE_FADE_DISTANCE));
		}
		// Far away the relief is smaller than a pixel, there the steps through the height map are left out (a large part
		//	of the cost of the parallax mapping in a big resolution, like the eyes of a headset):
		static const float PARALLAX_FADE_START = 10;
		static const float PARALLAX_FADE_END = 16;
		parallax_strength *= (half)saturate((PARALLAX_FADE_END - dist) / (PARALLAX_FADE_END - PARALLAX_FADE_START));

		ParallaxOcclusionMapping_Impl(
			uvsets,
			surface.V,
			GetFaceAxis(edge_encoded) > 0 ? (half3x3)GetFaceBasis(GetFaceAxis(edge_encoded), input.nor) : (half3x3)TBN,
			parallax_strength,
			tex,
			uv,
			uv_dx,
			uv_dy
		);
	}
#endif // PARALLAXOCCLUSIONMAPPING

#endif // OBJECTSHADER_USE_TANGENT


#ifdef OBJECTSHADER_USE_UVSETS

#ifndef INTERIORMAPPING
	[branch]
#ifdef PREPASS
	if (material.textures[BASECOLORMAP].IsValid())
#else
	if (material.textures[BASECOLORMAP].IsValid() && (GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
#endif // PREPASS
	{
		half4 base_map = material.textures[BASECOLORMAP].Sample(sampler_objectshader, uvsets);
		[branch]
		if (material.IsVertexFlow() && IsFlowing(edge_encoded) && !material.IsLava()) // (the crust of lava stays, see below)
		{
			const LiquidFlow flow = GetLiquidFlow(uvsets.xy, edge_encoded);
			base_map = material.textures[BASECOLORMAP].Sample(sampler_objectshader, float4(flow.uv0, uvsets.zw)) * flow.weight0 +
				material.textures[BASECOLORMAP].Sample(sampler_objectshader, float4(flow.uv1, uvsets.zw)) * (1 - flow.weight0);
		}
#if !defined(PREPASS) && !defined(DEPTHONLY) && !defined(WATER) && !defined(TRANSPARENT) && !defined(UNLIT)
		[branch]
		if (material.IsWorldColorNoise())
		{
			base_map.rgb = FlattenTiledColor(material.textures[BASECOLORMAP], sampler_objectshader, uvsets, base_map.rgb);
		}
#endif // !PREPASS && !DEPTHONLY && !WATER && !TRANSPARENT && !UNLIT
		surface.baseColor *= base_map;
	}
#endif // INTERIORMAPPING
	
#if defined(PREPASS) || defined(TRANSPARENT)
	[branch]
	if (material.textures[TRANSPARENCYMAP].IsValid())
	{
		surface.baseColor.a *= material.textures[TRANSPARENCYMAP].Sample(sampler_objectshader, uvsets).r;
	}
#endif // PREPASS || TRANSPARENT

	// The leaves of a leaf card thin out towards its border (the cards cast no shadows, see OBJECTSHADER_SKIP_LEAF_CARDS):
	[branch]
	if (material.GetAlphaTest() > 0 && IsLeafCard(edge_encoded))
	{
		surface.baseColor.a *= LeafCardKeep(uv0_pre_pom, edge_encoded);
	}

#endif // OBJECTSHADER_USE_UVSETS


#ifdef OBJECTSHADER_USE_COLOR
	surface.baseColor *= input.color;
#endif // OBJECTSHADER_USE_COLOR

// Opt-in per material (MaterialComponent::SetWorldColorNoise()), so characters, vegetation,
// liquids and UI materials do not receive world-space color noise.
#if !defined(PREPASS) && !defined(DEPTHONLY) && !defined(WATER) && !defined(TRANSPARENT) && !defined(UNLIT)
	[branch]
	if (material.IsWorldColorNoise())
	{
		surface.baseColor.rgb = ApplyBlockWorldColorNoise(surface.baseColor.rgb, pattern_P);
	}
#endif


#ifndef WATER
#ifdef OBJECTSHADER_USE_TANGENT
	[branch]
	if (material.textures[NORMALMAP].IsValid())
	{
		half2 bump_map = material.textures[NORMALMAP].Sample(sampler_objectshader, uvsets).rg;
		[branch]
		if (material.IsVertexFlow() && IsFlowing(edge_encoded) && !material.IsLava()) // (the crust of lava stays, see below)
		{
			const LiquidFlow flow = GetLiquidFlow(uvsets.xy, edge_encoded);
			bump_map = material.textures[NORMALMAP].Sample(sampler_objectshader, float4(flow.uv0, uvsets.zw)).rg * flow.weight0 +
				material.textures[NORMALMAP].Sample(sampler_objectshader, float4(flow.uv1, uvsets.zw)).rg * (1 - flow.weight0);
		}
		surface.bumpColor = half3(bump_map, 1);
		surface.bumpColor = surface.bumpColor * 2 - 1;
		// Normal maps use OpenGL convention (+G = up / -v), whereas TBN bitangent points along +dP/dv (down, required by POM):
		surface.bumpColor.g = -surface.bumpColor.g;
		surface.bumpColor.rg *= material.GetNormalMapStrength();
	}
#endif // OBJECTSHADER_USE_TANGENT
#endif // WATER

	surface.layerMask = material.layerMask & meshinstance.layerMask;


	half4 surfaceMap = 1;
#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[SURFACEMAP].IsValid())
	{
		surfaceMap = material.textures[SURFACEMAP].Sample(sampler_objectshader, uvsets);
	}
#endif // OBJECTSHADER_USE_UVSETS

#ifdef OBJECTSHADER_USE_EMISSIVE
	// Emissive map:
	surface.emissiveColor = material.GetEmissive();

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (any(surface.emissiveColor) && material.textures[EMISSIVEMAP].IsValid())
	{
		half4 emissiveMap = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, uvsets);
		[branch]
		if (material.IsVertexFlow() && IsFlowing(edge_encoded) && !material.IsLava())
		{
			const LiquidFlow flow = GetLiquidFlow(uvsets.xy, edge_encoded);
			emissiveMap = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, float4(flow.uv0, uvsets.zw)) * flow.weight0 +
				material.textures[EMISSIVEMAP].Sample(sampler_objectshader, float4(flow.uv1, uvsets.zw)) * (1 - flow.weight0);
		}
		[branch]
		if (material.IsLava())
		{
			// Lava (MaterialComponent::SetLava()): the alpha of the map is the heat of the surface, fixed to the crust. Its red
			//	is the pattern of the molten rock: two layers that drift against each other below the crust, their product
			//	changes its shape instead of sliding, so the glow wanders through the cracks.
			// Where the lava runs, most of the crust is gone: single plates stay as rafts that stand still (the blue of the
			//	surface map says which plates last longest, falling to 0 at their rims), the molten rock runs between and
			//	below them. It is viscous: it runs slowly, drawn out along its way, and its two layers take turns slowly,
			//	a quick turn made the whole surface pulse.
			const float2 drift = GetTime() * float2(0.011, 0.007);
			const float4 layer0 = float4(float2(uvsets.y, -uvsets.x) * 0.83 + drift, uvsets.zw);
			const float4 layer1 = float4(uvsets.xy * 1.37 + float2(0.37, 0.61) - drift.yx * 1.3, uvsets.zw);
			half molten = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, layer0).r * material.textures[EMISSIVEMAP].Sample(sampler_objectshader, layer1).r;
			half running = 0; // 0: still lava, 1: running
			half raft = 1; // 1: on the crust
			half flank = 0; // how far down the flank of a raft: 0 on its top, 1 at the molten rock
			half2 raft_tilt = 0; // how the normal leans on the flank of a raft
			half cooled = 0; // 1: molten rock right beside a raft
			[branch]
			if (material.IsVertexFlow() && IsFlowing(edge_encoded))
			{
				const float speed = length(edge_encoded);
				running = (half)saturate(speed * 40);
				// The rafts are slabs that lie on the molten rock. Their shape is a height of its own (the height map knows
				//	nothing of them, its relief is that of the whole crust): 1 on the top, sloping down to the level of the
				//	molten rock along the rim of the raft. The rank of a plate falls towards its rim, so the slope follows
				//	the torn outline of the plate and is a part of the raft itself.
				const half melted = (half)(0.38 + 6.5 * speed); // the faster, the fewer plates last
				const half slope_rank = 0.25h; // the flank takes this much of the rank
				#define LAVA_RAFT_SHAPE(place) saturate((material.textures[SURFACEMAP].SampleLevel(sampler_objectshader, float4(place, uvsets.zw), 1).b - melted) / slope_rank)
				half shape = saturate((surfaceMap.b - melted) / slope_rank);
				float2 melt_uv = uvsets.xy;
#ifdef OBJECTSHADER_USE_TANGENT
				// The view ray goes down from the level of the tops to the level of the molten rock and ends where it meets
				//	that shape: on a top, on a flank or on the molten rock. The place between the two last steps is found
				//	from their distances to the shape, so the steps do not show as stairs.
				const float3 view = normalize(float3(dot(surface.V, normalize(TBN[0])), dot(surface.V, normalize(TBN[1])), dot(surface.V, normalize(TBN[2]))));
				const float thickness = material.GetParallaxOcclusionMapping() * 1.2; // of the rafts, in uv
				const float2 reach = view.xy / max(view.z, 0.3) * thickness;
				[branch]
				if (shape < 1)
				{
					float depth_before = 0;
					float above_before = 1 - shape; // how far the ray is above the shape
					bool met = false;
					[unroll]
					for (int layer = 1; layer <= 8; ++layer)
					{
						const float depth = layer * 0.125;
						const float above = (1 - depth) - LAVA_RAFT_SHAPE(uvsets.xy - reach * depth);
						if (!met && above <= 0)
						{
							flank = (half)(depth_before + (depth - depth_before) * above_before / (above_before - above));
							met = true;
						}
						if (!met)
						{
							depth_before = depth;
							above_before = above;
						}
					}
					melt_uv -= reach * flank;
					shape = 1 - flank;
				}
				raft = saturate(shape * 12);
				const float rim = 0.003; // in uv
				const half rank = material.textures[SURFACEMAP].SampleLevel(sampler_objectshader, float4(melt_uv, uvsets.zw), 1).b;
				const half here = saturate((rank - melted) / slope_rank);
				raft_tilt = -half2(LAVA_RAFT_SHAPE(melt_uv + float2(rim, 0)) - here, LAVA_RAFT_SHAPE(melt_uv + float2(0, rim)) - here) * (half)(thickness / rim) * raft;
				raft_tilt *= min(1, 3 / max(length(raft_tilt), 0.001h));
				cooled = (1 - raft) * smoothstep(melted - 0.12h, melted, rank);
#endif // OBJECTSHADER_USE_TANGENT
				#undef LAVA_RAFT_SHAPE
				// What runs is only the fine pattern, drawn out along the way. Where the molten rock is bright in large stays
				//	in place (the blurred layers): the two turns of the flow show different places of the map, with the large
				//	pattern in them the whole surface went bright and dark as they took turns. Each turn is divided by its
				//	own mean around and their mix keeps its contrast, so the turns do not show.
				const LiquidFlow flow = GetLiquidFlow(melt_uv, edge_encoded * 0.35, 12.0);
				// (a turn comes and goes softly: with the plain ramp the surface gave a jolt whenever a turn was at its peak)
				const half turn = smoothstep(0, 1, flow.weight0);
				const float2 along = edge_encoded / speed;
				const float2 across = float2(along.y, -along.x);
				const float4 fine0 = float4(across * (dot(flow.uv0, across) * 1.8) + along * (dot(flow.uv0, along) * 1.1), uvsets.zw);
				const float4 fine1 = float4(across * (dot(flow.uv1, across) * 1.8) + along * (dot(flow.uv1, along) * 1.1), uvsets.zw);
				const half turn0 = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, fine0).r / max(material.textures[EMISSIVEMAP].SampleBias(sampler_objectshader, fine0, 5).r, 0.08h);
				const half turn1 = material.textures[EMISSIVEMAP].Sample(sampler_objectshader, fine1).r / max(material.textures[EMISSIVEMAP].SampleBias(sampler_objectshader, fine1, 5).r, 0.08h);
				const half fine = max(1 + (lerp(turn1, turn0, turn) - 1) * rsqrt(turn * turn + (1 - turn) * (1 - turn)), 0);
				const half large = material.textures[EMISSIVEMAP].SampleBias(sampler_objectshader, layer0, 4).r * material.textures[EMISSIVEMAP].SampleBias(sampler_objectshader, layer1, 4).r;
				molten = lerp(molten, lerp(0.22h, large, 0.35h) * (0.4h + 0.6h * min(fine, 2.0h)), running);
			}
			molten = min(molten * 2.6, 1.3);
			// Between the rafts the molten rock is open, their flanks glow dimly from below:
			const half open = running * (1 - raft);
			// (the rafts are cold: the glow of their cracks would look like molten rock running over them)
			half heat = lerp(emissiveMap.a * (1 - 0.9h * running), 0.42h * (1 - 0.6h * cooled), open);
			// (the foot of a flank glows from the molten rock beside it)
			heat += running * raft * 0.30h * flank * flank * flank;
			// It breathes slowly, every place at its own time:
			const half breath = 1 - 0.12h * (1 - running) * (1 - (half)sin(GetTime() * 0.8 + molten * 9 + dot(surface.P.xz, float2(228, 176) * WORLD_WAVE)));
			// The molten rock is smooth and level:
			surfaceMap.g = lerp(surfaceMap.g, 0.3h, open);
			surfaceMap.r = lerp(surfaceMap.r, 1, open);
#ifdef OBJECTSHADER_USE_TANGENT
			surface.bumpColor.rg = surface.bumpColor.rg * (1 - open) + raft_tilt * running;
#endif // OBJECTSHADER_USE_TANGENT
			const half temperature = saturate(heat * (0.28 + 0.80 * molten) * breath);
			// The color of glowing rock by its temperature: dark red, orange, then yellow and far brighter
			half3 glow = pow(temperature.xxx, half3(1.3, 2.9, 6.0)) * half3(1, 0.62, 0.30) * (1 + 1.5 * temperature * temperature * temperature);
			// Far away the cracks are smaller than a pixel and the heat in the map is their mean; the curve above would turn
			//	that into darkness, so the lake keeps the mean glow of its cracks there:
			const half far = (half)saturate((distance(surface.P, GetCamera().position) - 20.0) / 50.0);
			glow = lerp(glow, heat * half3(1, 0.35, 0.08) * 1.2, far);
			surface.emissiveColor *= glow;
			// Molten rock has no color of its own, it only glows:
			surface.baseColor.rgb *= 1 - 0.95 * smoothstep(0.3, 0.75, heat);
		}
		else if (material.IsSparkle())
		{
			surface.emissiveColor *= SparkleEmissive(emissiveMap, surface.V);
		}
		else
		{
			surface.emissiveColor *= emissiveMap.rgb * emissiveMap.a;
			if (material.IsGlowPulse())
			{
				surface.emissiveColor *= GlowPulse(emissiveMap.a, surface.P);
			}
		}
	}
#endif // OBJECTSHADER_USE_UVSETS

	surface.emissiveColor *= meshinstance.GetEmissive();
#endif // OBJECTSHADER_USE_EMISSIVE

#ifdef OBJECTSHADER_USE_UVSETS
#ifdef TERRAINBLENDED
	[branch]
	if (material.GetTerrainBlendRcp() > 0)
	{
		// Blend object into terrain material:
		ShaderTerrain terrain = GetScene().terrain;
		[branch]
		if(terrain.chunk_buffer >= 0)
		{
			int2 chunk_coord = floor((surface.P.xz - terrain.center_chunk_pos.xz) / terrain.chunk_size);
			if(chunk_coord.x >= -terrain.chunk_buffer_range && chunk_coord.x <= terrain.chunk_buffer_range && chunk_coord.y >= -terrain.chunk_buffer_range && chunk_coord.y <= terrain.chunk_buffer_range)
			{
				uint chunk_idx = flatten2D(chunk_coord + terrain.chunk_buffer_range, terrain.chunk_buffer_range * 2 + 1);
				ShaderTerrainChunk chunk = bindless_structured_terrain_chunks[descriptor_index(terrain.chunk_buffer)][chunk_idx];
				
				[branch]
				if(chunk.heightmap >= 0)
				{
					Texture2D terrain_heightmap = bindless_textures[NonUniformResourceIndex(descriptor_index(chunk.heightmap))];
					float2 chunk_min = terrain.center_chunk_pos.xz + chunk_coord * terrain.chunk_size;
					float2 chunk_max = terrain.center_chunk_pos.xz + terrain.chunk_size + chunk_coord * terrain.chunk_size;
					float2 terrain_uv = saturate(inverse_lerp(chunk_min, chunk_max, surface.P.xz));
					float terrain_height0 = terrain_heightmap.SampleLevel(sampler_linear_clamp, terrain_uv, 0).r;
					float terrain_height1 = terrain_heightmap.SampleLevel(sampler_linear_clamp, terrain_uv, 0, int2(1, 0)).r;
					float terrain_height2 = terrain_heightmap.SampleLevel(sampler_linear_clamp, terrain_uv, 0, int2(0, 1)).r;
					float3 P0 = float3(0, terrain_height0, 0); 
					float3 P1 = float3(1, terrain_height1, 0); 
					float3 P2 = float3(0, terrain_height2, 1);
					float3 terrain_normal = normalize(cross(P2 - P0, P1 - P0));
					float terrain_height = lerp(terrain.min_height, terrain.max_height, terrain_height0);
					float object_height = surface.P.y;
					float diff = (object_height - terrain_height) * material.GetTerrainBlendRcp();
					float blend = 1 - sqr(saturate(diff));
					//blend *= lerp(1, saturate((noise_gradient_3D(surface.P * 2) * 0.5 + 0.5) * 2), saturate(diff));
					//terrain_uv = lerp(saturate(inverse_lerp(chunk_min, chunk_max, surface.P.xz - surface.N.xz * diff)), terrain_uv, saturate(surface.N.y)); // uv stretching improvement: stretch in normal direction if normal gets horizontal
					ShaderMaterial terrain_material = load_material(chunk.materialID);
					terrain_uv = mad(terrain_uv, terrain_material.texMulAdd.xy, terrain_material.texMulAdd.zw);
					float4 terrain_baseColor = terrain_material.textures[BASECOLORMAP].Sample(sampler_objectshader, terrain_uv.xyxy);
					float4 terrain_bumpColor = terrain_material.textures[NORMALMAP].Sample(sampler_objectshader, terrain_uv.xyxy);
					float4 terrain_surfaceMap = terrain_material.textures[SURFACEMAP].Sample(sampler_objectshader, terrain_uv.xyxy);
					float3 terrain_emissiveMap = terrain_material.textures[EMISSIVEMAP].Sample(sampler_objectshader, terrain_uv.xyxy).rgb;
					surface.baseColor = lerp(surface.baseColor, terrain_baseColor, blend);
					surface.bumpColor = lerp(surface.bumpColor, terrain_bumpColor.rgb * 2 - 1, blend);
					surfaceMap = lerp(surfaceMap, terrain_surfaceMap, blend);
					surface.emissiveColor += terrain_emissiveMap * terrain_material.GetEmissive() * blend;
					input.nor = lerp(input.nor, terrain_normal, blend);
					TBN[2] = input.nor;
					surface.N = normalize(input.nor);
				}
			}
		}
	}
#endif // TERRAINBLENDED
#endif // OBJECTSHADER_USE_UVSETS

	[branch]
	if (!material.IsUsingSpecularGlossinessWorkflow())
	{
		// Premultiply these before evaluating decals:
		surfaceMap.g *= material.GetRoughness();
		surfaceMap.b *= material.GetMetalness();
		surfaceMap.a *= material.GetReflectance();
	}

#ifdef OBJECTSHADER_ORE_OVERLAY
	half3 ore_gem_fire_unit = 0;
	half ore_direct_shadow = 1.0h;
	half3 ore_noble_f0 = 0;
	half ore_noble_mask = 0;
	half ore_noble_glint = 0;
	[branch]
	if (material.IsOreOverlay() && material.textures[SHEENCOLORMAP].IsValid())
	{
		const float coverage = f16tof32(material.userdata.x);
		const float ore_scale = f16tof32(material.userdata.x >> 16u);
		const float style_blend = f16tof32(material.userdata.y);
		const float rock_height_bias = f16tof32(material.userdata.y >> 16u);
		const float rim_strength = f16tof32(material.userdata.z);
		const float sparkle_strength = f16tof32(material.userdata.z >> 16u);
		const float ore_seed = f16tof32(material.userdata.w);
		const float uv_scale = f16tof32(material.userdata.w >> 16u);

		const float3 T_unit = any(TBN[0]) ? normalize(TBN[0]) : float3(1, 0, 0);
		const float3 B_unit = any(TBN[1]) ? normalize(TBN[1]) : float3(0, 1, 0);
		const float3 N_geom = surface.N;
		// TEXTURE_TILE_METERS = 2.0 m (4 blocks of 0.5 m); texMulAdd.x = 2.0 / tile_meters -> 1 UV unit = 2.0 / texMulAdd.x meters:
		const float meters_per_uv = 2.0 / max(abs(material.texMulAdd.x), 1e-4);
		const float2 uv_dx = ddx_coarse(uv0_pre_pom);
		const float2 uv_dy = ddy_coarse(uv0_pre_pom);
		const float2 pom_uv_delta = uvsets.xy - uv0_pre_pom;
		const bool has_disp = material.textures[DISPLACEMENTMAP].IsValid();
		const float rock_h = has_disp
			? (float)material.textures[DISPLACEMENTMAP].Sample(sampler_objectshader, uvsets).r
			: 0.5;
		const float pom_fade_dist = saturate((16.0 - dist) * (1.0 / 6.0));
		const float pom_depth_m = (float)material.GetParallaxOcclusionMapping() * meters_per_uv * pom_fade_dist;
		const float3 P_pom = pattern_P
			+ (T_unit * pom_uv_delta.x + B_unit * pom_uv_delta.y) * meters_per_uv
			- N_geom * ((1.0 - rock_h) * pom_depth_m * 0.65);

#ifdef OBJECTSHADER_USE_COMMON
		const float ore_edge_raw = (float)input.ao_wet.w;
#else
		const float ore_edge_raw = 1.0;
#endif
		float deposit_fade;
		const float ore_taper = EvalOreDepositTaper(ore_edge_raw, uv0_pre_pom, material.texMulAdd.xy, P_pom, ore_seed, deposit_fade);

		[branch]
		if (style_blend > 0.82)
		{
			// 3D ray-traced polyhedral crystal mode:
			//	style_blend > 0.91 -> Diamond Ore (sharp {111} octahedral gems + TIR dispersion + starlight glitter)
			//	style_blend <= 0.91 -> Uranium Ore (stepped square-tabular Autunite crystal books in crusty olive-sage vugs)
			const bool is_tabular = (style_blend < 0.91);
			const uint seed_u = OreWangHash(uint(ore_seed * 100.0) ^ 0x13579bdfu);
			const float3x3 R_grid = OreGemRotMatrix(seed_u);
			const float3 N_grid = mul(R_grid, N_geom);
			const float3 s_off0 = float3(ore_seed * 0.37, ore_seed * 0.83, ore_seed * 1.29);

			const float gem_scale = is_tabular ? (ore_scale * 5.20) : (ore_scale * 3.45);
			const float gem_thresh = is_tabular ? 0.02 : saturate(1.0 - coverage * 3.65);

			// Construct eye ray entering the POM slab (fades tangent parallax past 14m or extreme >74deg grazing):
			const float VdotN_raw = dot(surface.V, N_geom);
			const float VdotN_safe = max(VdotN_raw, 0.28);
			const float3 V_tan_raw = surface.V - N_geom * VdotN_raw;
			float gem_par_fade = saturate((16.0 - dist) * (1.0 / 5.0));
			if (material.IsParallaxEdgeFade() && material.IsEdgeBevel())
			{
				const float2 edge_d = DecodeEdgeDistance(edge_encoded);
				gem_par_fade *= smoothstep(0.0, 0.08, min(edge_d.x, edge_d.y));
			}
			const float3 V_ray = normalize(V_tan_raw * gem_par_fade + N_geom * VdotN_safe);
			const float3 D_world = -V_ray;

			// Crusty meta-autunite textures sampled uniformly per material; only applied inside actual 3D crystal vug sockets (gem_sock):
			half3 crust_tex = 0;
			half2 crust_nrm = 0;
			const bool has_crust_nrm = material.textures[CLEARCOATNORMALMAP].IsValid();
			if (is_tabular)
			{
				const float2 vug_uv = uvsets.xy * uv_scale + float2(ore_seed * 0.37, ore_seed * 0.71);
				const float4 vug_uv4 = float4(vug_uv, vug_uv);
				crust_tex = material.textures[SHEENCOLORMAP].Sample(sampler_objectshader, vug_uv4).rgb;
				if (has_crust_nrm)
				{
					crust_nrm = material.textures[CLEARCOATNORMALMAP].Sample(sampler_objectshader, vug_uv4).rg * 2.0h - 1.0h;
					crust_nrm.g = -crust_nrm.g;
				}
			}

			const float slab_depth = clamp(pom_depth_m * 0.65, 0.016 * pom_fade_dist, 0.023 * pom_fade_dist);
			float z_rock = (pom_depth_m > 0.001) ? ((1.0 - rock_h) * slab_depth) : 0.013;
			if (is_tabular)
			{
				z_rock += 0.007 * pom_fade_dist;
			}
			const float t_rock = z_rock / max(dot(V_ray, N_geom), 0.28);

			const float3 P_surf_grid = mul(R_grid, pattern_P);
			const float3 P_mid_grid = mul(R_grid, pattern_P + D_world * 0.010);
			const float3 D_dir_grid = mul(R_grid, D_world);

			float gem_t = 1e6;
			float gem_thick = 0.0;
			float gem_ridge = 0.0;
			float gem_sock = 0.0;
			float3 gem_sock_dir_grid = 0;
			float3 gem_N_grid = N_grid;
			float3 gem_Npav_grid = -N_grid;
			float3 gem_q_loc = 0;
			uint gem_rot_hash = 1u;
			uint gem_hit_meta = 0u;

			if (ore_taper > 0.001)
			{
				EvalOreGemRay(
					P_surf_grid * gem_scale + s_off0, P_mid_grid * gem_scale + s_off0, D_dir_grid * gem_scale, N_grid,
					t_rock, gem_scale, gem_thresh, ore_taper, is_tabular, seed_u ^ 0x243f6a88u,
					gem_t, gem_ridge, gem_thick, gem_sock, gem_sock_dir_grid, gem_N_grid, gem_Npav_grid, gem_q_loc, gem_rot_hash, gem_hit_meta
				);
			}

			const float mask = (gem_t < 1e5) ? saturate((t_rock - gem_t) * 1800.0) : 0.0;
			const float vug_mask = is_tabular ? (smoothstep(0.62, 0.92, gem_sock - 0.24 * (rock_h - 0.5)) * deposit_fade) : 0.0;

			if (is_tabular && vug_mask > 0.001 && mask < 0.999)
			{
				// Crusty pale-sage & dark moss-olive meta-autunite strictly inside deep multi-crystal crevices (never haloing outer square edges):
				const float cl_n = saturate(0.45 + 0.85 * OreNoise3D(P_pom * 22.0 + s_off0));
				const half3 crust_col = lerp(half3(0.016h, 0.032h, 0.004h), crust_tex * half3(0.68h, 0.74h, 0.42h), (half)cl_n);
				if ((GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
				{
					surface.baseColor.rgb = lerp(surface.baseColor.rgb, crust_col, (half)vug_mask);
				}
				if (has_crust_nrm)
				{
					surface.bumpColor.rg = lerp(surface.bumpColor.rg, surface.bumpColor.rg * 0.30h + crust_nrm * 1.15h, (half)vug_mask);
				}
				surfaceMap = lerp(surfaceMap, half4(1.0h, 0.48h, 0.0h, 0.05h), (half)vug_mask);
			}

			if (gem_sock > 0.01 && mask < 0.999)
			{
				// Subtle inward rock-socket bevel around every Diamond & Uranium crystal pocket:
				const float3 sock_dir_w = mul(transpose(R_grid), gem_sock_dir_grid);
				const float2 sock_bump = float2(dot(sock_dir_w, T_unit), dot(sock_dir_w, B_unit))
					* (gem_sock * (1.0 - 0.45 * gem_sock) * 0.95 * min(rim_strength, 1.35) * deposit_fade);
				surface.bumpColor.rg += (half2)(sock_bump * (1.0 - mask));
			}

			const float ao_gain = is_tabular ? 0.46 : 0.62;
			float outer_ao = 1.0 - ao_gain * min(rim_strength, 1.35) * deposit_fade * (gem_sock > 0.0 ? pow(gem_sock, 1.5) : 0.0) * (1.0 - mask);
			surface.occlusion *= (half)saturate(lerp(outer_ao, 1.0, mask));

			if (mask > 0.001)
			{
				const float dist_fade = saturate(1.0 - max(dist - 18.0, 0.0) * 0.04);
				const float3 gem_N_raw = normalize(mul(transpose(R_grid), gem_N_grid));
				const float3 gem_Npav_world = normalize(mul(transpose(R_grid), gem_Npav_grid));
				const float3x3 R_w2c = mul(OreGemRotMatrix(gem_rot_hash), R_grid);
				float3 gem_N_shaded = gem_N_raw;

				const float t0_len = max(length(TBN[0]), 1e-4);
				const float t1_len = max(length(TBN[1]), 1e-4);
				const float t2_len = max(length(TBN[2]), 1e-4);

				if (is_tabular)
				{
					// Tabular tetragonal Autunite crystal plates & stacked micaceous books:
					float3 rv1_h, rv2_h;
					OreGemHouseholderAxesTabular(gem_rot_hash, N_grid, rv1_h, rv2_h);
					const float3 n_loc = OreGemRotFwd(gem_N_grid, rv1_h, rv2_h);
					const float is_basal = smoothstep(0.68, 0.88, abs(n_loc.y));
					const float3 c_up_world = normalize(mul(transpose(R_grid), OreGemRotInv(float3(0.0, 1.0, 0.0), rv1_h, rv2_h)));

					// Parallel micaceous sheet cleavage steps along side bevels of thick Autunite crystal books:
					const float lam_wave = sin(gem_q_loc.y * 36.0);
					gem_N_shaded = normalize(gem_N_shaded + c_up_world * (lam_wave * 0.17 * (1.0 - is_basal)));
					const float zn = dot(gem_N_shaded, N_geom);
					if (zn < 0.22)
					{
						gem_N_shaded = normalize(gem_N_shaded + (0.22 - zn) * N_geom);
					}
					const float3 gem_N_world = normalize(lerp(N_geom, gem_N_shaded, dist_fade));

					const float r_dark1 = float((gem_hit_meta >> 8u) & 0xFFu) * (1.0 / 255.0);
					const float r_dark2 = float((gem_hit_meta >> 16u) & 0xFFu) * (1.0 / 255.0);
					const bool is_tier2 = (gem_hit_meta & 1u) != 0u;
					const float r_dark = is_tier2 ? r_dark2 : r_dark1;
					const float olive_dark = (r_dark < 0.38) ? (0.52 + 0.44 * (r_dark * (1.0 / 0.38))) : (0.12 * r_dark);

					// Concentric square/rectangular growth zoning on {001} plates + sulfur-canary {101} bevel rims:
					const float sq_r = saturate(max(abs(gem_q_loc.x), abs(gem_q_loc.z)));
					const float sq_band = 0.5 + 0.5 * cos(sq_r * 16.0 + r_dark * 6.283);
					const float z_body = saturate(0.26 + 0.54 * sq_r + 0.20 * sq_band + (1.0 - is_basal) * 0.08 * lam_wave);
					const float z_sulfur = saturate(gem_ridge * 0.82 + smoothstep(0.74, 0.99, sq_r) * 0.42);

					const half3 deep_chartreuse = half3(0.036h, 0.078h, 0.003h);
					const half3 vivid_autunite = half3(0.275h, 0.430h, 0.008h);
					const half3 bright_sulfur = half3(0.75h, 0.88h, 0.045h);
					half3 aut_col = lerp(deep_chartreuse, vivid_autunite, (half)z_body);
					aut_col = lerp(aut_col, bright_sulfur, (half)z_sulfur);
					const half3 olive_tone = lerp(half3(1.0h, 1.0h, 1.0h), half3(0.18h, 0.26h, 0.12h), (half)olive_dark);
					aut_col *= olive_tone;

					if ((GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
					{
						surface.baseColor.rgb = lerp(surface.baseColor.rgb, aut_col, (half)mask);
					}

					const half3 gem_bump = half3(
						(half)(dot(gem_N_world, T_unit) / t0_len),
						(half)(dot(gem_N_world, B_unit) / t1_len),
						(half)(max(dot(gem_N_world, N_geom), 0.22) / t2_len)
					);
					surface.bumpColor = lerp(surface.bumpColor, gem_bump, (half)mask);

					// Vitreous-pearly mirror {001} basal plates catch crisp square specular glints + deep crevice AO between overlapping plates:
					const half aut_rough = (half)lerp(0.18, 0.068, is_basal * (1.0 - 0.45 * gem_ridge));
					const half aut_ao = (half)saturate(0.36 + 0.64 * gem_thick);
					surfaceMap = lerp(surfaceMap, half4(aut_ao, aut_rough, 0.0h, 0.12h), (half)mask);

#ifdef OBJECTSHADER_USE_EMISSIVE
					if (sparkle_strength > 0.0)
					{
						// Subtle natural uranyl-ion rim fluorescence along thin chartreuse crystal edges (no polka-dot glitter):
						const float fluor = (0.025 + 0.075 * z_sulfur) * (1.0 - 0.65 * olive_dark) * saturate(sparkle_strength);
						surface.emissiveColor += half3(0.22h, 0.44h, 0.015h) * (half)(fluor * mask);
					}
#endif // OBJECTSHADER_USE_EMISSIVE
				}
				else
				{
					const float zn = dot(gem_N_shaded, N_geom);
					if (zn < 0.24)
					{
						gem_N_shaded = normalize(gem_N_shaded + (0.24 - zn) * N_geom);
					}
					const float3 gem_N_world = normalize(lerp(N_geom, gem_N_shaded, dist_fade));

					const half4 fire_and_seam = EvalOreGemInternalFire(
						surface.V, gem_N_raw, gem_Npav_world, gem_q_loc, gem_thick, R_w2c, (float3)GetSunDirection()
					);
					ore_gem_fire_unit = fire_and_seam.rgb * (half)(mask * saturate(sparkle_strength * 0.36));

					// Deep glassy obsidian-ice absorption core + crisp frosty highlight along razor-sharp 3D facet ridges:
					const float edge_catch = 0.35 + 1.45 * saturate(gem_N_raw.y * 0.65 + dot(gem_N_raw, (float3)GetSunDirection()) * 0.45);
					const half3 gem_core = half3(0.012h, 0.022h, 0.036h);
					const half3 gem_edge = half3(0.78h, 0.90h, 1.0h) * (half)(gem_ridge * 0.24 * edge_catch + (float)fire_and_seam.a * 0.035);
					const half3 gem_col = gem_core + gem_edge;

					if ((GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
					{
						surface.baseColor.rgb = lerp(surface.baseColor.rgb, gem_col, (half)mask);
					}

					const half3 gem_bump = half3(
						(half)(dot(gem_N_world, T_unit) / t0_len),
						(half)(dot(gem_N_world, B_unit) / t1_len),
						(half)(max(dot(gem_N_world, N_geom), 0.24) / t2_len)
					);
					surface.bumpColor = lerp(surface.bumpColor, gem_bump, (half)mask);

					const half gem_rough = lerp(0.016h, 0.11h, (half)gem_ridge);
					surfaceMap = lerp(surfaceMap, half4(1.0h, gem_rough, 0.0h, 0.20h), (half)mask);

#ifdef OBJECTSHADER_USE_EMISSIVE
					if (sparkle_strength > 0.0)
					{
						const float glitter_fade = saturate(1.0 - max(dist - 16.0, 0.0) * 0.06);
						const float3 P_hit = pattern_P + D_world * gem_t;
						const half3 glit = EvalOreGemGlitter(P_hit, surface.V, ore_seed);
						surface.emissiveColor += glit * (half)(sparkle_strength * mask * glitter_fade);
					}
#endif // OBJECTSHADER_USE_EMISSIVE
				}
			}
		}
		else
		{
			// Unified 3D composite Heightfield-POM + inward rock furrow + direct-light self-shadowing:
			const bool is_coal = (style_blend < 0.07);
			const bool is_noble_metal = (style_blend >= 0.08 && style_blend <= 0.19);
			const bool is_crystal_ore = (style_blend >= 0.38);
			const float groove_w = is_noble_metal ? 0.22 : 0.068;
			const float2 ore_uv_off = float2(ore_seed * 0.37, ore_seed * 0.71);
			const float2 ore_dx = uv_dx * uv_scale;
			const float2 ore_dy = uv_dy * uv_scale;

			// Sample smooth macro host height (~4-6 cm bedding grooves/hollows, mip 3.5) so veins follow real stone
			//	structure without 1 mm stone grit crumpling flat crystal faces or misaligning the furrow:
			const float rock_h_mac0 = has_disp
				? (float)material.textures[DISPLACEMENTMAP].SampleLevel(sampler_objectshader, float4(uv0_pre_pom, uv0_pre_pom), 3.5).r
				: 0.5;
			const float field_0 = (ore_taper > 0.001) ? EvalOreVeinField(pattern_P, coverage, ore_scale, style_blend, ore_seed) : -1.0;
			const float signed_0 = (ore_taper > 0.001)
				? ((field_0 + (0.5 - rock_h_mac0) * rock_height_bias * 0.085 * ore_taper) - (1.0 - coverage * ore_taper))
				: -1.0;

			[branch]
			if (ore_taper > 0.001 && deposit_fade > 0.001 && signed_0 > -(groove_w + 0.09))
			{
				// 3-point finite difference on the flat face (including spatial deposit taper): exact smooth gradient pointing TOWARD the ore,
				//	and 1-FMA linear signed field inside the POM & self-shadow loops (zero quad-derivative noise):
				const float step_m = 0.008;
				const float step_uv = step_m / meters_per_uv;
				const float2 uv_px = uv0_pre_pom + float2(step_uv, 0.0);
				const float2 uv_py = uv0_pre_pom + float2(0.0, step_uv);
				const float r_mac_px = has_disp ? (float)material.textures[DISPLACEMENTMAP].SampleLevel(sampler_objectshader, float4(uv_px, uv_px), 3.5).r : 0.5;
				const float r_mac_py = has_disp ? (float)material.textures[DISPLACEMENTMAP].SampleLevel(sampler_objectshader, float4(uv_py, uv_py), 3.5).r : 0.5;
				float dummy_df_px, dummy_df_py;
				const float taper_px = EvalOreDepositTaper(ore_edge_raw, uv_px, material.texMulAdd.xy, pattern_P + T_unit * step_m, ore_seed, dummy_df_px);
				const float taper_py = EvalOreDepositTaper(ore_edge_raw, uv_py, material.texMulAdd.xy, pattern_P + B_unit * step_m, ore_seed, dummy_df_py);
				const float signed_px = (EvalOreVeinField(pattern_P + T_unit * step_m, coverage, ore_scale, style_blend, ore_seed)
					+ (0.5 - r_mac_px) * rock_height_bias * 0.085 * taper_px) - (1.0 - coverage * taper_px);
				const float signed_py = (EvalOreVeinField(pattern_P + B_unit * step_m, coverage, ore_scale, style_blend, ore_seed)
					+ (0.5 - r_mac_py) * rock_height_bias * 0.085 * taper_py) - (1.0 - coverage * taper_py);
				const float2 grad_s_m = float2(signed_px - signed_0, signed_py - signed_0) / step_m;
				const float2 grad_s_uv = grad_s_m * meters_per_uv;

				const float host_pom_uv = (float)material.GetParallaxOcclusionMapping();
				const float host_relief_m = (has_disp && host_pom_uv > 0.0) ? (host_pom_uv * meters_per_uv) : 0.014;
				const float rim_clamped = clamp(rim_strength, 0.45, 1.50);
				const float groove_depth_m = (is_coal ? 0.0075 : (is_noble_metal ? 0.0032 : 0.0080)) * rim_clamped * deposit_fade;
				const float crystal_amp_m = (is_coal ? 0.0145 : (is_noble_metal ? 0.0065 : 0.0115)) * rim_clamped;
				const float base_lift_m = (is_coal ? 0.0050 : (is_noble_metal ? 0.0 : 0.0035)) * rim_clamped;

				float pom_fade = pom_fade_dist;
				if (material.IsParallaxEdgeFade() && material.IsEdgeBevel())
				{
					const float2 edge_d = DecodeEdgeDistance(edge_encoded);
					pom_fade *= smoothstep(0.0, 0.12, min(edge_d.x, edge_d.y));
				}

				// Pick the descriptor, not the texture: the SPIR-V backend of DXC can't select between two texture handles
				//	with ?: ("casting to type 'Texture2D<...>' unimplemented"):
				const int disp_tex_descriptor = has_disp
					? material.textures[DISPLACEMENTMAP].texture_descriptor
					: material.textures[SHEENCOLORMAP].texture_descriptor;
				Texture2D<half4> disp_tex = bindless_textures_half4[MakeUniformResourceIndex(disp_tex_descriptor)];
				Texture2D<half4> sheen_tex = material.textures[SHEENCOLORMAP].GetTexture();

				// Tangent-space view direction matching ParallaxOcclusionMapping_Impl (normalized, seamless handover at g_furrow == 0):
				const float3 V_tbn = normalize(float3(dot(surface.V, T_unit), dot(surface.V, B_unit), dot(surface.V, N_geom)));
				const float2 v_uv_per_m = (pom_fade / meters_per_uv) * V_tbn.xy;

				float2 uv_hit = uvsets.xy;
				float Z_hit = host_relief_m * (1.0 - rock_h);
				bool pom_updated = false;

				[branch]
				if (pom_fade > 0.005)
				{
					const float band_w = smoothstep(-(groove_w + 0.07), -(groove_w + 0.004), signed_0) * deposit_fade;
					const float Z_start = -0.012;
					const float Z_end = host_relief_m + groove_depth_m;
					const uint N_STEPS = 28u;
					const float dZ_step = (Z_end - Z_start) / float(N_STEPS);

					float prev_Z = Z_start;
					float prev_surf = EvalOreCompositeDepth(
						uv0_pre_pom - Z_start * v_uv_per_m, uv0_pre_pom, signed_0, grad_s_uv,
						has_disp, disp_tex, sheen_tex, uv_dx, uv_dy, ore_uv_off, uv_scale, ore_dx, ore_dy,
						host_relief_m, groove_w, groove_depth_m, base_lift_m, crystal_amp_m, is_coal, is_noble_metal,
						pattern_P, T_unit, B_unit, abs(N_geom), meters_per_uv, ore_seed
					);
					float cur_Z = Z_start;
					float cur_surf = prev_surf;
					bool hit = (prev_Z >= prev_surf);

					[loop]
					for (uint si = 1u; si <= N_STEPS && !hit; ++si)
					{
						cur_Z = Z_start + float(si) * dZ_step;
						cur_surf = EvalOreCompositeDepth(
							uv0_pre_pom - cur_Z * v_uv_per_m, uv0_pre_pom, signed_0, grad_s_uv,
							has_disp, disp_tex, sheen_tex, uv_dx, uv_dy, ore_uv_off, uv_scale, ore_dx, ore_dy,
							host_relief_m, groove_w, groove_depth_m, base_lift_m, crystal_amp_m, is_coal, is_noble_metal,
							pattern_P, T_unit, B_unit, abs(N_geom), meters_per_uv, ore_seed
						);
						if (cur_Z >= cur_surf)
						{
							hit = true;
							break;
						}
						prev_Z = cur_Z;
						prev_surf = cur_surf;
					}

					if (hit)
					{
						const float next_diff = cur_Z - cur_surf;
						const float prev_diff = prev_surf - prev_Z;
						const float denom = next_diff + prev_diff;
						const float weight = (denom > 1e-5) ? saturate(prev_diff / denom) : 0.0;
						Z_hit = lerp(prev_Z, cur_Z, weight);
					}
					else
					{
						Z_hit = Z_end;
					}
					uv_hit = lerp(uvsets.xy, uv0_pre_pom - Z_hit * v_uv_per_m, band_w);
					pom_updated = true;

					// 6-step horizon self-shadow raymarch toward the sun (crystal-on-crystal + furrow-lip cast shadows):
					const float3 L_sun = (float3)GetSunDirection();
					const float3 L_tbn = float3(dot(L_sun, T_unit), dot(L_sun, B_unit), dot(L_sun, N_geom));
					[branch]
					if (L_tbn.z > 0.05)
					{
						const float Lz_safe = max(L_tbn.z, 0.24);
						const float2 l_uv_dir = L_tbn.xy / meters_per_uv;
						float occ = 0.0;
						// (a loop, not unrolled: each step inlines the whole relief, six copies made the shader several times
						//	larger and minutes slower to compile. The steps 1.8, 3.8, 6.8, 10.8, 15.8 and 22 mm come from a
						//	formula, a table indexed in a loop would go to slow memory. Once the shadow is full it stops.)
						[loop]
						for (uint sk = 0u; sk < 6u && occ < 1.0; ++sk)
						{
							const float sk_f = float(sk);
							const float tk = 0.0018 + sk_f * (0.0015 + 0.0005 * sk_f) + (sk == 5u ? 0.0002 : 0.0);
							const float Z_ray_k = Z_hit - tk * Lz_safe;
							const float2 uv_k = uv_hit + tk * l_uv_dir;
							const float Z_surf_k = EvalOreCompositeDepth(
								uv_k, uv0_pre_pom, signed_0, grad_s_uv,
								has_disp, disp_tex, sheen_tex, uv_dx, uv_dy, ore_uv_off, uv_scale, ore_dx, ore_dy,
								host_relief_m, groove_w, groove_depth_m, base_lift_m, crystal_amp_m, is_coal, is_noble_metal,
								pattern_P, T_unit, B_unit, abs(N_geom), meters_per_uv, ore_seed
							);
							if (Z_surf_k < Z_ray_k)
							{
								const float frac_k = float(sk + 1u) * (1.0 / 6.0);
								occ = max(occ, saturate((Z_ray_k - Z_surf_k) * 185.0 * (1.0 - 0.38 * frac_k)));
							}
						}
						const float shadow_str = is_noble_metal ? 0.42 : 0.80;
						ore_direct_shadow = (half)(1.0 - shadow_str * occ * pom_fade * saturate(L_tbn.z * 4.0));
					}
				}

				const float2 duv_hit = uv_hit - uv0_pre_pom;
				const float3 P_hit = pattern_P + (T_unit * duv_hit.x + B_unit * duv_hit.y) * meters_per_uv;
				float deposit_fade_hit;
				const float taper_hit = EvalOreDepositTaper(ore_edge_raw, uv_hit, material.texMulAdd.xy, P_hit, ore_seed, deposit_fade_hit);
				const float r_mac_hit = has_disp
					? (float)material.textures[DISPLACEMENTMAP].SampleLevel(sampler_objectshader, float4(uv_hit, uv_hit), 3.5).r
					: 0.5;
				const float h_rock_hit = has_disp
					? (float)disp_tex.SampleGrad(sampler_linear_wrap, uv_hit, uv_dx, uv_dy).r
					: 0.5;
				const float field_hit = EvalOreVeinField(P_hit, coverage, ore_scale, style_blend, ore_seed);
				const float signed_hit = (field_hit + (0.5 - r_mac_hit) * rock_height_bias * 0.085 * taper_hit) - (1.0 - coverage * taper_hit);

				// Re-sample host rock at uv_hit so the rock inside the inward-curved furrow has coherent parallax UVs:
				const float4 hit_uvsets = float4(uv_hit, uvsets.zw);
				const float4 uv_dx4 = float4(uv_dx, uv_dx);
				const float4 uv_dy4 = float4(uv_dy, uv_dy);
				if (pom_updated)
				{
					if (material.textures[BASECOLORMAP].IsValid() && (GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
					{
						half4 base_hit = material.textures[BASECOLORMAP].SampleGrad(sampler_objectshader, hit_uvsets, uv_dx4, uv_dy4);
						if (material.IsWorldColorNoise())
						{
							base_hit.rgb = FlattenTiledColor(material.textures[BASECOLORMAP], sampler_objectshader, hit_uvsets, base_hit.rgb);
						}
						surface.baseColor = material.GetBaseColor() * base_hit;
#ifdef OBJECTSHADER_USE_COLOR
						surface.baseColor *= input.color;
#endif
						if (material.IsWorldColorNoise())
						{
							surface.baseColor.rgb = ApplyBlockWorldColorNoise(surface.baseColor.rgb, pattern_P);
						}
					}
					if (material.textures[NORMALMAP].IsValid())
					{
						half2 bump_hit = material.textures[NORMALMAP].SampleGrad(sampler_objectshader, hit_uvsets, uv_dx4, uv_dy4).rg;
						surface.bumpColor = half3(bump_hit * 2.0h - 1.0h, 1.0h);
						surface.bumpColor.g = -surface.bumpColor.g;
						surface.bumpColor.rg *= material.GetNormalMapStrength();
					}
					if (material.textures[SURFACEMAP].IsValid())
					{
						surfaceMap = material.textures[SURFACEMAP].SampleGrad(sampler_objectshader, hit_uvsets, uv_dx4, uv_dy4);
						if (!material.IsUsingSpecularGlossinessWorkflow())
						{
							surfaceMap.g *= material.GetRoughness();
							surfaceMap.b *= material.GetMetalness();
							surfaceMap.a *= material.GetReflectance();
						}
					}
				}

				// Sample ore albedo + linear height (Alpha), normal, and PBR surface at unwarped planar ore_uv:
				const float2 ore_uv = uv_hit * uv_scale + ore_uv_off;
				const float4 ore_uvsets = float4(ore_uv, ore_uv);
				const float4 ore_dx4 = float4(ore_dx, ore_dx);
				const float4 ore_dy4 = float4(ore_dy, ore_dy);
				const half4 ore_rgba = material.textures[SHEENCOLORMAP].SampleGrad(sampler_objectshader, ore_uvsets, ore_dx4, ore_dy4);
				const half3 ore_col_raw = ore_rgba.rgb;
				const float h_tex_hit = (float)ore_rgba.a;

				// Physical-meter signed distance border: consistent millimeter/centimeter feathering across all slice slopes,
				//	interleaving with host stone micro-relief and extending a 1.5-1.9 cm dusty/streaky metallic halo on precious metals:
				const float inv_grad_m = 1.0 / clamp(length(grad_s_m), 2.5, 22.0);
				const float d_m = signed_hit * inv_grad_m;
				const float edge_crag_m = OreNoise3D(P_hit * 28.0 + float3(ore_seed * 2.9, 5.1, ore_seed * 4.3)) * (is_noble_metal ? 0.0048 : 0.0024)
					+ OreNoise3D(P_hit * 86.0 + float3(ore_seed * 7.1, 1.9, ore_seed * 6.7)) * (is_noble_metal ? 0.0026 : 0.0013)
					+ OreNoise3D(P_hit * 190.0 + float3(ore_seed * 4.7, 8.3, ore_seed * 2.1)) * (is_noble_metal ? 0.0014 : 0.0006);
				const float h_gain_m = is_noble_metal ? 0.0055 : (is_crystal_ore ? 0.0052 : 0.0038);
				const float rock_gain_m = is_noble_metal ? 0.0052 : 0.0044;
				const float d_edge_m = d_m + edge_crag_m + (h_tex_hit - 0.44) * h_gain_m - (h_rock_hit - 0.50) * rock_gain_m;
				const float ore_core = smoothstep(
					is_noble_metal ? -0.0032 : -0.0020,
					is_noble_metal ? 0.0072 : (is_crystal_ore ? 0.0028 : 0.0048),
					d_edge_m
				);
				const float contact_rim = ore_core * (1.0 - ore_core) * 4.0;
				float ore_grain = 0.0;
				half2 sat_bump = 0;
				if (is_noble_metal && d_edge_m > -0.019 && ore_core < 0.999)
				{
					// True 1.5-1.9 cm feathered, streaky & dusty metallic rock-impregnation halo clinging to stone ridges & cracks:
					const float fringe_t = smoothstep(-0.019, 0.0035, d_edge_m);
					const float streak_n = saturate(0.48
						+ 0.68 * OreNoise3D(P_hit * 48.0 + float3(ore_seed * 6.1, 2.7, ore_seed * 3.9))
						+ 0.48 * OreNoise3D(P_hit * 135.0 + float3(ore_seed * 2.3, 8.1, ore_seed * 7.3)));
					const float dust_mask = saturate((streak_n - (1.0 - fringe_t) * 0.52) * 1.95);
					const float rock_catch = 0.52 + 0.58 * h_rock_hit;
					ore_grain = pow(fringe_t, 1.25) * dust_mask * (0.48 + 0.62 * h_tex_hit) * rock_catch * 0.88 * (1.0 - ore_core) * deposit_fade_hit;
				}
				else if (!is_crystal_ore && !is_coal && !is_noble_metal && d_edge_m > -0.011 && ore_core < 0.999)
				{
					const float ore_halo = smoothstep(-0.011, 0.001, d_edge_m) * (1.0 - ore_core) * deposit_fade_hit;
					const float grain_noise = (ore_halo > 0.02)
						? (OreNoise3D(P_hit * 62.0 + float3(ore_seed * 3.1, 7.3, ore_seed * 1.9)) * 0.5 + 0.5)
						: 0.0;
					const float grain_cut = 0.78 - 0.26 * ore_halo;
					ore_grain = (ore_halo > 0.02) ? smoothstep(grain_cut, grain_cut + 0.045, grain_noise) * 0.85 : 0.0;
				}
				const float mask = max(ore_core, ore_grain);

				const float tone_n = OreNoise3D(P_hit * 1.7 + float3(ore_seed * 0.43, 3.1, 7.7));
#ifdef OBJECTSHADER_USE_COLOR
				half3 ore_col = ore_col_raw * lerp(1.0h.xxx, input.color.rgb, is_noble_metal ? 0.35h : 0.70h) * (0.93h + 0.14h * (half)tone_n);
#else
				half3 ore_col = ore_col_raw * (0.93h + 0.14h * (half)tone_n);
#endif
				// Subtle host-stone macro shading transfer (kept minimal on precious metals so dark basalt/slate never dulls gold):
				if (material.textures[BASECOLORMAP].IsValid())
				{
					const half3 host_here = (half3)material.textures[BASECOLORMAP].SampleGrad(sampler_objectshader, hit_uvsets, uv_dx4, uv_dy4).rgb;
					const half3 host_mean = (half3)material.textures[BASECOLORMAP].SampleLevel(sampler_objectshader, hit_uvsets, 9).rgb;
					const half3 luma = half3(0.2126h, 0.7152h, 0.0722h);
					const float shade = (float)dot(host_here, luma) / max((float)dot(host_mean, luma), 0.004);
					const float shade_exp = is_noble_metal ? 0.08 : (is_coal ? 0.16 : (is_crystal_ore ? 0.22 : 0.35));
					const float s_lo = is_noble_metal ? 0.88 : 0.72;
					const float s_hi = is_noble_metal ? 1.15 : 1.28;
					ore_col *= (half)clamp(pow(shade, shade_exp), s_lo, s_hi);
				}

				const half2 ore_nrm_map = material.textures[CLEARCOATNORMALMAP].IsValid()
					? material.textures[CLEARCOATNORMALMAP].SampleGrad(sampler_objectshader, ore_uvsets, ore_dx4, ore_dy4).rg
					: half2(0.5h, 0.5h);
				half2 ore_nrm_rg = ore_nrm_map * 2.0h - 1.0h;
				ore_nrm_rg.g = -ore_nrm_rg.g;
				half4 ore_surf = material.textures[CLEARCOATMAP].IsValid()
					? material.textures[CLEARCOATMAP].SampleGrad(sampler_objectshader, ore_uvsets, ore_dx4, ore_dy4)
					: half4(1.0h, 0.4h, 0.0h, 0.06h);

				// Coal-specific 3D cleat blocks & hackly shading (other ores keep their own planar crystal facets!):
				float coal_facets = 1.0;
				float3 coal_grad = 0;
				if (is_coal && mask > 0.001)
				{
					float3 grad_blk;
					const float blk = CoalCleatBlocks(P_hit, ore_seed, abs(N_geom), grad_blk);
					const float3 f_off = float3(ore_seed * 5.3, ore_seed * 11.7, ore_seed * 17.1);
					const float3 hk_p = P_hit * float3(90.0, 30.0, 90.0) + f_off;
					const float4 hk = OreNoise3DGrad(hk_p);
					const float hk_fade = saturate((6.0 - dist) * 0.25);
					const float hk_val = 1.0 - saturate(abs(hk.x) * 1.6);
					const float3 hk_d = (abs(hk.x) * 1.6 < 1.0) ? (-1.6 * sign(hk.x) * hk.yzw * float3(90.0, 30.0, 90.0) * 0.32 * hk_fade) : 0;
					coal_facets = 0.16 + 0.84 * (0.76 * blk + 0.24 * hk_val);
					coal_grad = 0.84 * (0.76 * grad_blk + 0.24 * hk_d);

					const float facets01 = saturate(coal_facets);
					ore_col *= (half)(0.26 + 1.32 * facets01 * sqrt(facets01));
					ore_surf.g = clamp((half)lerp(0.92, 0.56, saturate(coal_facets * 1.2)), 0.54h, 0.95h);
					ore_surf.a = clamp(ore_surf.a, 0.052h, 0.090h);
				}

				const float nrm_str = (float)material.GetNormalMapStrength();
				const float dist_fade = saturate(1.0 - max(dist - 18.0, 0.0) * 0.04);

				// 1. Outward-domed ore rim normal + 3D mineral-lip contact bevel (disabled on flush noble-metal seams so thin veins never puff into sausages):
				half2 ore_macro_bump = 0;
				const float crown_w = is_noble_metal ? 0.055 : 0.090;
				const float u_c_hit = saturate(signed_hit / crown_w);
				if (!is_noble_metal && nrm_str > 0 && rim_strength > 0 && mask > 0.001)
				{
					const float dcrown_du = (u_c_hit < 1.0) ? ((1.0 - u_c_hit) * (1.30 + 1.05 * u_c_hit)) : 0.0;
					float2 c_slope = -grad_s_m * ((dcrown_du / crown_w) * (base_lift_m + 0.5 * crystal_amp_m) * 0.95);
					const float grad_len = max(length(grad_s_m), 1e-4);
					c_slope += (-grad_s_m / grad_len) * (contact_rim * 0.70 * rim_clamped);
					if (is_coal)
					{
						c_slope += float2(-dot(coal_grad, T_unit), -dot(coal_grad, B_unit)) * (0.075 * rim_clamped);
					}
					const float c_len = length(c_slope);
					const float c_max = is_coal ? 2.40 : 1.45;
					if (c_len > c_max)
					{
						c_slope *= c_max / c_len;
					}
					ore_macro_bump = (half2)(c_slope * dist_fade);
				}

				// 2. Rock-fracture-modulated inward host cleft around the vein (fades cleanly to 0 at deposit borders):
				const float cleft_w = is_noble_metal ? 0.065 : groove_w;
				half2 groove_bump = 0;
				if (nrm_str > 0 && signed_hit < 0.0 && signed_hit > -cleft_w && deposit_fade_hit > 0.001)
				{
					const float u_g = -signed_hit / cleft_w;
					const float rock_give_hit = 0.68 + 0.64 * (1.0 - h_rock_hit);
					float2 g_slope = grad_s_m * ((2.0 * groove_depth_m * (1.0 - u_g) / cleft_w) * 1.15 * rock_give_hit * deposit_fade_hit);
					const float g_len = length(g_slope);
					if (g_len > 1.35)
					{
						g_slope *= 1.35 / g_len;
					}
					groove_bump = (half2)(g_slope * dist_fade);
				}

				const float edge_t = smoothstep(-0.024, 0.0, signed_hit);
				const float groove_t = smoothstep(-cleft_w, 0.0, signed_hit);
				const float outer_ao = (1.0 - (is_coal ? 0.62 : (is_noble_metal ? 0.22 : 0.52)) * rim_clamped * deposit_fade_hit * (edge_t > 0.0 ? pow(edge_t, 1.5) : 0.0) * (1.0 - mask))
					* (1.0 - (is_noble_metal ? 0.18 : 0.45) * deposit_fade_hit * groove_t * groove_t * (1.0 - mask));
				const float inner_ao = is_coal
					? lerp(0.46, 1.05, saturate(coal_facets * 1.12))
					: (is_noble_metal ? lerp(0.84, 1.05, saturate(h_tex_hit)) : lerp(0.54, 1.06, saturate(h_tex_hit)));
				const float contact_crevice = contact_rim * (0.32 + 0.36 * (1.0 - h_tex_hit));
				const float depth_ao = lerp(outer_ao, inner_ao, mask) * (1.0 - (is_noble_metal ? 0.08 : 0.28) * contact_crevice);
				ore_surf.g = saturate(ore_surf.g + (half)((is_noble_metal ? 0.06 : 0.15) * contact_crevice));

				if ((GetFrame().options & OPTION_BIT_DISABLE_ALBEDO_MAPS) == 0)
				{
					if (edge_t > 0.001 && mask < 0.999)
					{
						const half stain = (half)((is_coal ? 0.26 : (is_noble_metal ? 0.06 : 0.16)) * deposit_fade_hit * edge_t * edge_t * (1.0 - mask));
						surface.baseColor.rgb *= (1.0h - stain);
					}
					surface.baseColor.rgb = lerp(surface.baseColor.rgb, ore_col, (half)mask);
				}
				if (nrm_str > 0)
				{
					const half rock_carry = is_noble_metal
						? lerp(0.72h, 0.28h, (half)ore_core)
						: (is_coal ? 0.18h : (is_crystal_ore ? 0.08h : lerp(0.55h, 0.20h, (half)ore_core)));
					const half ore_nrm_scale = is_noble_metal ? min((half)(nrm_str * 1.18), 1.60h) : min((half)(nrm_str * 1.15), 1.65h);
					const half2 rock_nrm = surface.bumpColor.rg;
					const half2 rock_furrow_nrm = rock_nrm + groove_bump;
					const half2 mineral_nrm = rock_nrm * rock_carry + ore_nrm_rg * ore_nrm_scale + ore_macro_bump + sat_bump;
					surface.bumpColor.rg = lerp(rock_furrow_nrm, mineral_nrm, (half)mask);
					surface.bumpColor.b = 1.0h;
				}
				const half host_occlusion = surfaceMap.r;
				surfaceMap = lerp(surfaceMap, ore_surf, (half)mask);
				surfaceMap.r = lerp(host_occlusion, host_occlusion * ore_surf.r, (half)mask);
				surface.occlusion *= (half)saturate(depth_ao);

				if (is_noble_metal && mask > 0.001)
				{
					ore_noble_mask = (half)(mask * saturate((ore_surf.b - 0.50h) * 2.2h));
					ore_noble_f0 = ore_col;
					if (sparkle_strength > 0 && mask > 0.15)
					{
						const half sp = OreSparkle(P_hit * 1.35, surface.V, ore_seed);
						ore_noble_glint = (half)(sparkle_strength * mask * saturate(h_tex_hit * 1.4)) * sp;
					}
				}
#ifdef OBJECTSHADER_USE_EMISSIVE
				else if (sparkle_strength > 0 && mask > 0.15)
				{
					const half sp = OreSparkle(P_hit, surface.V, ore_seed);
					surface.emissiveColor += ore_col * ((half)(sparkle_strength * mask) * sp * ore_direct_shadow);
				}
#endif // OBJECTSHADER_USE_EMISSIVE
			}
		}
	}
#endif // OBJECTSHADER_ORE_OVERLAY

#ifdef TILEDFORWARD
	const uint flat_tile_index = GetFlatTileIndex(pixel, camera);
#endif // TILEDFORWARD

#ifndef PREPASS
#ifndef WATER
#ifdef TILEDFORWARD
	TiledDecals(surface, surfaceMap, sampler_objectshader, flat_tile_index, camera);
#endif // TILEDFORWARD
#endif // WATER
#endif // PREPASS


#ifndef WATER
#if defined(OBJECTSHADER_USE_UVSETS) && defined(OBJECTSHADER_USE_NORMAL)
	[branch]
	if (material.IsEdgeBevel())
	{
		surface.N = EdgeBevelNormal(surface.N, camera_offset, edge_encoded, material.GetEdgeBevel());
#ifdef OBJECTSHADER_USE_TANGENT
		// The normal map is applied on the rounded surface:
		TBN[2] = surface.N;
		TBN[0] -= surface.N * dot(TBN[0], surface.N);
		TBN[1] -= surface.N * dot(TBN[1], surface.N);
#endif // OBJECTSHADER_USE_TANGENT
	}
#endif // OBJECTSHADER_USE_UVSETS && OBJECTSHADER_USE_NORMAL
#ifdef OBJECTSHADER_USE_TANGENT
	[branch]
	if (any(surface.bumpColor))
	{
		surface.N = normalize(mul(surface.bumpColor, TBN));
	}
#endif // OBJECTSHADER_USE_TANGENT
#endif // WATER


	half4 specularMap = 1;

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[SPECULARMAP].IsValid())
	{
		specularMap = material.textures[SPECULARMAP].Sample(sampler_objectshader, uvsets);
	}
#endif // OBJECTSHADER_USE_UVSETS


	surface.create(material, surface.baseColor, surfaceMap, specularMap);
	
	

#ifdef OBJECTSHADER_USE_COMMON
	half wet = input.ao_wet.y;
	if (wet > 0)
	{
		surface.albedo = lerp(surface.albedo, 0, wet); // darken color when wet
		surface.roughness = clamp(surface.roughness * saturate(sqr((1 - wet) * 2 - 1)), 0.01, 1); // decrease eoughness when wet, but only at shoreline, not deeper underwater (sand underwater shouldn't be shiny)
		surface.f0 = lerp(surface.f0, 0, wet); // decrease reflectance when wet (not shiny when fully underwater)
		surface.N = normalize(lerp(surface.N, input.nor, wet)); // blend to vertex normal when wet
	}

	// Under water (MaterialComponent::SetRainWetness() with 32768 added to the code in the atlas uv y): the x is how much of
	//	the light of the sun reaches the vertex through the water, it gets the caustics below, and no rain:
	half caustics_weight = 0;
	bool under_water = false;
	[branch]
	if (material.IsRainWetness())
	{
		under_water = input.atl.x > 0.5 && saturate(input.atl.y) * 65535.0 < 24575.5; // not on snow
		caustics_weight = under_water ? (half)saturate(input.atl.x * 2.0 - 1.0) : 0;
		// The light comes from above: walls get none (stretched over them the pattern became fine stripes)
		caustics_weight *= (half)saturate(input.nor.y * 2 - 0.5);
	}

	// The atlas uv y of MaterialComponent::SetRainWetness() is a 16 bit code: 8192 * the kind of surface (0: blocks,
	//	1: leaves, 2: thin plants, 3: snow, 7: a block of snow) and the climate for the snow (0 to 8191, interpolated):
	const uint rain_code = (uint)round(saturate(input.atl.y) * 65535.0);
	const uint rain_kind = (rain_code >> 13u) & 3u;
	const bool snow_block = (rain_code >> 13u) == 7u;
	const half snow_climate = (half)(rain_code & 8191u) / 8191.0;
	const float rain_reach = rain_kind == 3 ? saturate(input.atl.x) : saturate(input.atl.x * 2.0); // up to .5 rain, above it caustics

	// Rain on the surface (MaterialComponent::SetRainWetness()): the atlas uv tells how much rain reaches the vertex (x)
	//	and the kind of surface how it reacts to it (darkening and film). It gets darker, and the water film makes it smooth
	//	and fills the small bumps:
	[branch]
	if (material.IsRainWetness() && GetWeather().rain_wetness > 0 && !under_water)
	{
		const half rain_wet = (half)rain_reach * (half)GetWeather().rain_wetness;
		// Earth and stone soak the water up, get dark and wet; leaves a little darker with a shine; the thin grass cards
		//	only a little of both, a strong film makes them blue from the sky:
		const half darkening = rain_kind == 0 ? 0.40 : rain_kind == 1 ? 0.20 : rain_kind == 2 ? 0.15 : 0.05;
		const half film_strength = rain_kind == 0 ? 0.50 : rain_kind == 1 ? 0.45 : 0.15;
		// Surfaces that soak up water (darkening over 30 %, earth and stone) are damp with a thin film, and in patches fixed
		//	in the world on level tops the water stands in puddles with the full film. Leaves and grass have an even film.
		//	A medium film everywhere made the ground pale from the sky:
		half film = film_strength;
		half wall_darkening = 1;
		[branch]
		if (darkening > 0.3)
		{
			const half patches = (half)saturate(WorldNoise(pattern_P, 0.7) * 1.2 + 0.5);
			const half level = (half)saturate(input.nor.y * 4 - 3);
			// A sharp border: between damp and puddle the roughness passes the medium range, which reflects the bright sky
			//	widely and showed as light outlines around the puddles:
			const half puddle = smoothstep(0.6, 0.62, patches) * level;
			film = film_strength * lerp(0.4, 2.0, puddle);
			// On walls the water runs down in streaks, they are fixed in the world:
			const half wall = (half)saturate(1.5 - abs(input.nor.y) * 2);
			const half streak = wall > 0 ? (half)smoothstep(-0.15, 0.35, WorldNoise(pattern_P, float3(2.3, 0.28, 2.3))) : 0;
			film = lerp(film, film_strength * lerp(0.5, 1.7, streak), wall);
			wall_darkening = lerp(1.0, lerp(0.95, 1.3, streak), wall);
		}
		film = saturate(film) * rain_wet;
		surface.albedo *= saturate(1.0 - darkening * wall_darkening * rain_wet);
		surface.roughness = lerp(surface.roughness, 0.08, film);
		// The vertex normal turned to the side that is seen (double sided leaves and grass flip the shading normal):
		float3 flat_normal = input.nor;
		flat_normal = dot(flat_normal, surface.N) < 0 ? -flat_normal : flat_normal;
		surface.N = normalize(lerp(surface.N, flat_normal, film * 0.3));
	}

	half3 snow_glitter = 0;

	// Snow (WeatherComponent::snow_cover) on what faces up and sees the sky, above the snow line:
#if !defined(WATER) && !defined(UNLIT)
	[branch]
	if (material.IsRainWetness() && GetWeather().snow_line_range > 0 && !under_water && (rain_reach > 0.01 || rain_kind == 3))
	{
		const float3 snow_P = surface.P;
		const float2 snow_dx = ddx_coarse(camera_offset.xz);
		const float2 snow_dy = ddy_coarse(camera_offset.xz);
		const float2 snow_dy_P = float2(ddx_coarse(camera_offset.y), ddy_coarse(camera_offset.y));
		const float snow_large = WorldNoise(pattern_P, 0.11); // a ragged line and drifts
		const float above = snow_P.y - (GetWeather().snow_line + snow_climate * GetWeather().snow_line_range) + snow_large * 6.0;
		// The fallen snow, and the snow that stays all the time high above the line:
		float snow_amount = max(GetWeather().snow_cover * smoothstep(-6.0, 6.0, above), smoothstep(20.0, 70.0, above));
		// Near the line the snow mesh is closed before the drifts are. Where it has no room (a step of one block) and beyond its
		//	distance the ground must not show through either, so the cover is at least what the depth makes it:
		snow_amount = max(snow_amount, smoothstep(0.01, 0.05, SnowDepth(snow_P.y, snow_climate)));
		[branch]
		if (snow_amount > 0.01 || rain_kind == 3)
		{
			// Double sided leaves and grass flip the shading normal, the snow lies on the upper side of the mesh:
			float facing = saturate(input.nor.y * 1.4 - 0.3);
			// Walls hold a thinner cover with gaps, the wind blows it there:
			const float snow_wall = rain_kind == 0 ? saturate(1.5 - abs(input.nor.y) * 2) : 0;
			facing = max(facing, 0.45 * snow_wall);
			[branch]
			if (rain_kind == 0 && facing < 1)
			{
				const float2 snow_edge = abs(DecodeEdgeDistance(edge_encoded));
				// The chamfer at the top of a wall belongs to the cover above it: the snow hangs a little over the edge
				if (surface.N.y > 0.25 && input.nor.y > -0.5)
					facing = max(facing, saturate(surface.N.y * 1.6) * (1 - saturate(min(snow_edge.x, snow_edge.y) * 20 - 1)));
				// Deep snow covers a step of one block. On narrow ledges the snow mesh runs out to nothing, the bare steps looked
				//	like holes in the cover. (The game gives those sides the full rain, other walls .85 of it: STEP_RAIN)
				facing = max(facing, snow_wall * 0.9 * smoothstep(0.05, 0.15, SnowDepth(snow_P.y, snow_climate)) * saturate((rain_reach - 0.88) * 10));
			}
			if (rain_kind == 1)
				facing = max(facing, 0.35); // the twigs of the crowns hold it on the sides too
			else if (rain_kind == 2)
				facing = 0.6;
			// Fires and torches keep it away (from the level SNOW_WARM_LIGHT of the game):
			const float snow_warm = material.IsBlockLight() ? smoothstep(7.5, 9.5, input.ao_wet.z * 15.0 + snow_large) : 0.0;
			const float exposure = saturate(rain_reach * 1.15) * facing * (1 - snow_warm);
			// It starts in spots and closes, the spots are fixed in the world:
			const float snow_fine = WorldNoise(pattern_P, 1.7) * 0.5 + WorldNoise(pattern_P, 6.3) * 0.25;
			float threshold = 0.55 + snow_fine * 0.45 + snow_large * 0.2;
#if defined(OBJECTSHADER_USE_UVSETS) && defined(OBJECTSHADER_USE_TANGENT) && defined(PARALLAXOCCLUSIONMAPPING)
			// It lies in the hollows of the relief first and leaves its ridges bare, on a wall it stays on the ledges:
			[branch]
			if (rain_kind == 0 && material.textures[DISPLACEMENTMAP].IsValid())
			{
				const float relief_height = material.textures[DISPLACEMENTMAP].Sample(sampler_objectshader, uvsets).r;
				const float ledge = surface.N.y - normalize(input.nor).y;
				threshold += (relief_height - 0.5) * lerp(0.7, 0.35, snow_wall) - ledge * 0.6 * snow_wall;
			}
#endif // OBJECTSHADER_USE_UVSETS && OBJECTSHADER_USE_TANGENT && PARALLAXOCCLUSIONMAPPING
			threshold = saturate(threshold);
			const float snow_filled = snow_amount * exposure;
			// The first flakes lie as a dust of single grains, then the spots grow together:
			const float snow_grain = WorldNoise(pattern_P, 31.0) * 0.5 + 0.5;
			const float snow_dust = smoothstep(0.75, 0.45, snow_grain + 0.35 - snow_filled * 1.6) * saturate(snow_filled * 5.0) * (rain_kind == 0 ? lerp(0.55, 0.15, snow_wall) : 0.15);
			const float snow = rain_kind == 3 ? 1.0 : // the snow mesh itself
				max(snow_dust, smoothstep(threshold - 0.15, threshold + 0.15, snow_filled * 1.3) * saturate(snow_filled * 4.0));
			float3 snow_color = float3(0.88, 0.91, 0.96);
			float3 snow_normal = input.nor;
			if (rain_kind == 3 && !snow_block)
			{
				// The mesh is lifted by the shader, its slope is seen from the positions. Softened towards the top:
				float3 slope = normalize(cross(ddx_coarse(camera_offset), ddy_coarse(camera_offset)));
				slope = dot(slope, surface.V) < 0 ? -slope : slope;
				snow_normal = normalize(lerp(float3(0, 1, 0), slope, 0.5));
			}
			const float3 snow_face = snow_normal;
			// The texture lies on the side of the world that the surface faces:
			const float3 snow_axis = abs(input.nor);
			float2 snow_uv = pattern_P.xz * 0.5;
			float2 snow_uv_dx = snow_dx * 0.5;
			float2 snow_uv_dy = snow_dy * 0.5;
			if (snow_axis.y < max(snow_axis.x, snow_axis.z))
			{
				const bool along_z = snow_axis.x > snow_axis.z;
				snow_uv = float2(along_z ? pattern_P.z : pattern_P.x, pattern_P.y) * 0.5;
				snow_uv_dx = float2(along_z ? snow_dx.y : snow_dx.x, snow_dy_P.x) * 0.5;
				snow_uv_dy = float2(along_z ? snow_dy.y : snow_dy.x, snow_dy_P.y) * 0.5;
			}
			[branch]
			if (GetWeather().texture_snow_color >= 0)
			{
				snow_color = bindless_textures[descriptor_index(GetWeather().texture_snow_color)].SampleGrad(sampler_aniso_wrap, snow_uv, snow_uv_dx, snow_uv_dy).rgb;
			}
			[branch]
			if (GetWeather().texture_snow_normal >= 0 && (rain_kind == 0 || rain_kind == 3) && snow_wall < 0.5)
			{
				const float2 snow_bump = bindless_textures[descriptor_index(GetWeather().texture_snow_normal)].SampleGrad(sampler_aniso_wrap, snow_uv, snow_uv_dx, snow_uv_dy).rg * 2 - 1;
				const float3 snow_relief = snow_axis.y >= max(snow_axis.x, snow_axis.z) ? float3(snow_bump.x, 0, -snow_bump.y) :
					snow_axis.x > snow_axis.z ? float3(0, -snow_bump.y, snow_bump.x) : float3(snow_bump.x, -snow_bump.y, 0);
				snow_normal = normalize(snow_face + snow_relief * 0.7);
			}
			snow_color *= 0.55; // fresh snow reflects more, but with the sun of the game the image was blown out
			snow_normal = dot(snow_normal, surface.N) < -0.2 ? -snow_normal : snow_normal;
			surface.albedo = lerp(surface.albedo, (half3)snow_color, (half)snow);
			surface.f0 = lerp(surface.f0, 0.02, (half)snow);
			surface.roughness = lerp(surface.roughness, 0.8, (half)snow);
			if (rain_kind != 2)
			{
				// Thin snow follows what it lies on: the relief stays until the cover is nearly closed, on walls it always shows
				//	(turned at the same pace as the color, a dust of snow looked like a cloth drawn over the block)
				const float snow_closed = rain_kind == 0 ? smoothstep(0.7, 1.0, snow) * (1 - 0.7 * snow_wall) : snow;
				surface.N = normalize(lerp(surface.N, snow_normal, snow_closed));
			}
			// The glitter of the diamonds on the snow, with bigger and sparser points. It gets the light below, with the
			//	shadows. Farther away the points are smaller than a pixel and would flicker:
			const float glitter_fade = saturate((16.0 - dist) / 10.0);
			[branch]
			if (glitter_fade > 0 && snow > 0.3)
			{
				const float3 glitter_P = pattern_P * 0.42;
				const uint glitter_hash = OreHash3(int3(floor(glitter_P * 290.0 + 43.7 * 4.3)));
				if ((glitter_hash & 3u) == 0)
					snow_glitter = EvalOreGemGlitter(glitter_P, surface.V, 43.7) * (half)(glitter_fade * snow * 1.8);
			}
		}
	}
#endif // !WATER && !UNLIT
#endif // OBJECTSHADER_USE_COMMON


#ifdef OBJECTSHADER_USE_UVSETS
	// Secondary occlusion map:
	[branch]
	if (material.IsOcclusionEnabled_Secondary() && material.textures[OCCLUSIONMAP].IsValid())
	{
		surface.occlusion *= material.textures[OCCLUSIONMAP].Sample(sampler_objectshader, uvsets).r;
	}
#endif // OBJECTSHADER_USE_UVSETS


#ifdef ANISOTROPIC
	surface.aniso.strength = material.GetAnisotropy();
	surface.aniso.direction = half2(material.GetAnisotropyCos(), material.GetAnisotropySin());

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[ANISOTROPYMAP].IsValid())
	{
		half2 anisotropyTexture = material.textures[ANISOTROPYMAP].Sample(sampler_objectshader, uvsets).rg * 2 - 1;
		surface.aniso.strength *= length(anisotropyTexture);
		surface.aniso.direction = mul(half2x2(surface.aniso.direction.x, surface.aniso.direction.y, -surface.aniso.direction.y, surface.aniso.direction.x), normalize(anisotropyTexture));
	}
#endif // OBJECTSHADER_USE_UVSETS

	surface.aniso.T = normalize(mul(TBN, half3(surface.aniso.direction, 0)));

#endif // ANISOTROPIC


#ifdef SHEEN
	surface.sheen.color = material.GetSheenColor();
	surface.sheen.roughness = material.GetSheenRoughness();

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[SHEENCOLORMAP].IsValid())
	{
		surface.sheen.color *= material.textures[SHEENCOLORMAP].Sample(sampler_objectshader, uvsets).rgb;
	}
	[branch]
	if (material.textures[SHEENROUGHNESSMAP].IsValid())
	{
		surface.sheen.roughness *= material.textures[SHEENROUGHNESSMAP].Sample(sampler_objectshader, uvsets).a;
	}
#endif // OBJECTSHADER_USE_UVSETS
#endif // SHEEN


#ifdef CLEARCOAT
	surface.clearcoat.factor = material.GetClearcoat();
	surface.clearcoat.roughness = material.GetClearcoatRoughness();
	surface.clearcoat.N = input.nor;

#ifdef OBJECTSHADER_USE_UVSETS
	[branch]
	if (material.textures[CLEARCOATMAP].IsValid())
	{
		surface.clearcoat.factor *= material.textures[CLEARCOATMAP].Sample(sampler_objectshader, uvsets).r;
	}
	[branch]
	if (material.textures[CLEARCOATROUGHNESSMAP].IsValid())
	{
		surface.clearcoat.roughness *= material.textures[CLEARCOATROUGHNESSMAP].Sample(sampler_objectshader, uvsets).g;
	}
#ifdef OBJECTSHADER_USE_TANGENT
	[branch]
	if (material.textures[CLEARCOATNORMALMAP].IsValid())
	{
		half3 clearcoatNormalMap = half3(material.textures[CLEARCOATNORMALMAP].Sample(sampler_objectshader, uvsets).rg, 1);
		clearcoatNormalMap = clearcoatNormalMap * 2 - 1;
		clearcoatNormalMap.g = -clearcoatNormalMap.g;
		surface.clearcoat.N = mul(clearcoatNormalMap, TBN);
	}
#endif // OBJECTSHADER_USE_TANGENT

	surface.clearcoat.N = normalize(surface.clearcoat.N);
#if defined(TRANSPARENT) && defined(OBJECTSHADER_USE_UVSETS)
	if (refraction_thickness > 0)
	{
		// Sub-pixel reflections from the narrow bevel strips read as bright grid lines.
		surface.roughness = lerp(max(surface.roughness, 0.35), surface.roughness, ice_edge_weight);
		surface.clearcoat.roughness = lerp(0.42, surface.clearcoat.roughness, ice_edge_weight);
		surface.clearcoat.factor *= lerp(0.35, 1, ice_edge_weight);
	}
#endif // TRANSPARENT && OBJECTSHADER_USE_UVSETS

#endif // OBJECTSHADER_USE_UVSETS
#endif // CLEARCOAT

	surface.sss = material.GetSSS();
	surface.sss_inv = material.GetSSSInverse();

#ifdef WATER
	surface.extinction = material.GetSheenColor().rgb; // Note: sheen color is repurposed as extinction color for water
#endif // WATER

#if !defined(WATER) && !defined(PREPASS) && !defined(DEPTHONLY) && !defined(TRANSPARENT) && !defined(ENVMAPRENDERING) && defined(OBJECTSHADER_USE_NORMAL)
	// VoxelSandbox: the lines of the unstable grid on the blocks (GridShimmer), only while the grid is unstable
	[branch]
	if (GetWeather().grid_shimmer > 0 && material.IsBlockLight() && material.GetAlphaTest() == 0)
	{
		surface.emissiveColor += GridShimmer(pattern_P, normalize(input.nor), GetWeather().grid_shimmer, GetTime());
	}
	// VoxelSandbox: the thing a hand aims at glows (FocusGlow), the left and the right hand
	FocusGlow(surface.P, GetWeather().focus_place[0], GetWeather().focus_glow[0], surface.baseColor, surface.emissiveColor);
	FocusGlow(surface.P, GetWeather().focus_place[1], GetWeather().focus_glow[1], surface.baseColor, surface.emissiveColor);
#endif

	surface.pixel = pixel;
	surface.screenUV = ScreenCoord;

#if !defined(WATER) && !defined(PREPASS) && !defined(DEPTHONLY)
	{
		// Geometric specular AA: widen roughness on sub-pixel chamfers and distant block edges to eliminate shimmer
		//	(kept tight on noble-metal mirror facets so crystalline metallic gleam is not blurred into matte sand):
		const float3 dndu = ddx_coarse(surface.N);
		const float3 dndv = ddy_coarse(surface.N);
		const float variance = dot(dndu, dndu) + dot(dndv, dndv);
		float max_aa_var = 0.18;
#ifdef OBJECTSHADER_ORE_OVERLAY
		if (ore_noble_mask > 0.05h)
		{
			max_aa_var = 0.025;
		}
#endif
		const float kernelRoughness2 = min(2.0 * variance, max_aa_var);
		surface.roughness = (half)sqrt(saturate((float)surface.roughness * (float)surface.roughness + kernelRoughness2));
	}
#endif

	surface.update();

	// Use the sky hemisphere for thin cards, independent of which face the
	// camera sees. This replaces the existing lookup; it adds no probe sample.
	half3 ambient = GetAmbient(surface.IsThinSurface() ? float3(0, 1, 0) : surface.N);
#ifdef OBJECTSHADER_USE_COMMON
	// Where little of the sky is seen its light has come over walls and ceilings: from no direction any more, and in the
	//	color of the glass or the ice it came through.
	[branch]
	if (surface.sky_light < 0.75h)
	{
		const half3 all_around = (GetAmbient(float3(0, 1, 0)) + GetAmbient(float3(0, -1, 0)) + GetAmbient(float3(1, 0, 0)) +
			GetAmbient(float3(-1, 0, 0)) + GetAmbient(float3(0, 0, 1)) + GetAmbient(float3(0, 0, -1))) / 6.0h;
		// (a little of it stays, so that the edges of the blocks can be told)
		ambient = lerp(ambient, all_around, 0.85h * (1 - smoothstep(0.15h, 0.75h, surface.sky_light)));
	}
	ambient *= input.sky_tint;
#endif // OBJECTSHADER_USE_COMMON
	ambient = lerp(ambient, ambient * surface.sss.rgb, saturate(surface.sss.a));

	Lighting lighting;
	lighting.create(0, 0, ambient, 0);

	
	half4 color = surface.baseColor;

#ifdef WATER
	// Seen from the air a back face of the water lies behind a front face of it (the far side of a waterfall, of a column
	//	of water): the refraction of the front face already shows what is behind, and the back face, taken for a surface
	//	seen from under the water, filled the whole way from the eye with the color of the water. Which of the two was drawn
	//	last depended on the direction. VoxelSandbox: material.userdata.x is 1 while the camera is under water.
	[branch]
	if (!is_frontface && material.userdata.x == 0)
	{
		discard;
	}
	// The film of water on a salt flat (VoxelSandbox: LIQUID_MIRROR_TINT, no red in the vertex color): it lies still,
	//	mirrors far more than open water and the wet salt below it is darker, so the sky and the land stand in it.
	//	input.color is the base color times the vertex color, so the red is compared with the base color (the water
	//	itself has almost no red, against the bare value every water was such a mirror):
	half water_mirror = 0;
#ifdef OBJECTSHADER_USE_COLOR
	[branch]
	if (material.IsUsingVertexColors())
	{
		water_mirror = (half)saturate(1 - input.color.r / max(material.GetBaseColor().r, 0.001) * 2);
		color.r = lerp(color.r, material.GetBaseColor().r, water_mirror);
	}
#endif // OBJECTSHADER_USE_COLOR
	//NORMALMAP
	half2 bumpColor0 = 0;
	half2 bumpColor1 = 0;
	half2 bumpColor2 = 0;
	const float water_cam_dist = distance(surface.P, camera.position);
	const float water_wave_fade = saturate(1.0 - (water_cam_dist - 18.0) / 90.0);
	// How rough the water is (VoxelSandbox), the factor of its wave slopes: the wind of the weather (wind.direction, 0.14
	//	long in clear weather, 0.48 in a storm) roughens open water in the gusts that bend the plants (windCS.hlsl), which
	//	run over it with the wind field, and in smaller cat's paws within them. Water without the open sky above it lies
	//	nearly still (input.atl.x: how much of the rain reaches it, 0 in caves), so does the film of a salt flat
	//	(water_mirror). Flowing water is rough by its speed (below)
	const ShaderWind water_wind = GetWeather().wind;
	const half water_breeze = (half)saturate((length(water_wind.direction.xz) - 0.06) / 0.42);
	const half water_open = (half)smoothstep(0.05, 0.6, input.atl.x);
	// The sides of the water (input.nor: the face, not the waves) get no rain, input.atl.x is 0 there. Where water stands
	//	against the air at a side it pours over an edge (the steps of a river, the curtain of a fall), so a side without a
	//	flow of its own slides down (its uv: v points down):
	const bool water_side = abs(input.nor.y) < 0.5;
	const float2 water_flow = water_side && !IsFlowing(edge_encoded) ? float2(0, 0.16) : edge_encoded;
	const bool water_runs = material.IsVertexFlow() && IsFlowing(water_flow);
	// Still water away from the sky (a lake in a cave) lies like a dark mirror too, a little less than a salt flat; a brook
	//	that runs through the cave stays alive:
	water_mirror = max(water_mirror, (half)((1 - water_open) * (water_runs ? 0 : 0.85)));
	const float2 water_gust_uv = surface.P.xz * (WIND_FIELD_SCALE * max(0.01, water_wind.wavesize)) + water_wind.field_offset - water_wind.gust_offset;
	const half water_gust = smoothstep(0.2h, 0.8h, lerp(lerp(WaterGustNoise(water_gust_uv, 4), WaterGustNoise(water_gust_uv + 0.41, 8), 0.24h),
		WaterGustNoise(water_gust_uv + 0.73, 16), 0.35h));
	half water_chop = lerp(0.3h, 0.85h + water_breeze * (1.0h + 3.4h * water_gust), water_open);
	half water_flow_speed = 0; // 0 to 1, how fast flowing water runs
	// Ice: the thin edge grows in patches, flowing water and the sides of the water stay free (VoxelSandbox: a river that
	//	runs slowly freezes too, LIQUID_ICE_FLOW, a faster one stays open)
	half ice = 0;
	[branch]
	if (GetWeather().snow_line_range > 0 && input.atl.x > 0.5 && !(material.IsVertexFlow() && dot(edge_encoded, edge_encoded) > 0.1 * 0.1))
	{
		const float ice_amount = IceAmount(surface.P.y - 0.03, input.atl);
		const float ice_edge = WorldNoise(pattern_P, float3(0.23, 0, 0.23)) * 0.35 + WorldNoise(pattern_P, float3(1.1, 0, 1.1), float3(0, 7.7, 0)) * 0.2;
		ice = (half)(smoothstep(0.0, 0.12, ice_amount * 1.5 - 0.35 + ice_edge) * step(0.02, ice_amount) * smoothstep(0.6, 0.7, input.atl.x));
		ice = ice_amount > 0.98 ? (half)smoothstep(0.6, 0.7, input.atl.x) : ice;
	}
	// The edge of the ice around a hole
	const bool ice_edge_face = abs(input.nor.y) < 0.5 && input.atl.x > 0.003 && GetWeather().snow_line_range > 0;
	ice = ice_edge_face ? 1 : ice;
	[branch]
	if (material.textures[NORMALMAP].IsValid())
	{
		Texture2D<half4> texture_normalmap = bindless_textures_half4[descriptor_index(material.textures[NORMALMAP].texture_descriptor)];
		const float2 UV_normalMap = material.textures[NORMALMAP].GetUVSet() == 0 ? uvsets.xy : uvsets.zw;
		// The uv of the mesh without the drift of the waves with the wind (texMulAdd.zw, VoxelSandbox ChunkRenderer::Update):
		const float2 water_uv = UV_normalMap - material.texMulAdd.zw;
		// Two octaves that run with the wind, the turned capillary ripples faster than the broad swells, NormalGL green
		//	negated for TBN (the drift wraps at 25, where both repeat):
		const float2 uv0 = UV_normalMap;
		const float2 raw_uv1 = water_uv * 2.13 + material.texMulAdd.zw * 3.2;
		const float2 uv1 = float2(raw_uv1.x * 0.80 - raw_uv1.y * 0.60, raw_uv1.x * 0.60 + raw_uv1.y * 0.80);
		[branch]
		if (water_runs)
		{
			// Flowing water: the swells run along the flow, the ripples follow faster and grow with the speed
			const LiquidFlow swell = GetLiquidFlow(water_uv, water_flow);
			const LiquidFlow ripple = GetLiquidFlow(water_uv * 2.13, water_flow * 2.6);
			const half speed = (half)saturate(length(water_flow) * 4);
			water_flow_speed = speed;
			bumpColor0 = (2 * (texture_normalmap.Sample(sampler_objectshader, swell.uv0).rg * swell.weight0 +
				texture_normalmap.Sample(sampler_objectshader, swell.uv1).rg * (1 - swell.weight0)) - 1) * half2(1, -1);
			bumpColor1 = (2 * (texture_normalmap.Sample(sampler_objectshader, ripple.uv0).rg * ripple.weight0 +
				texture_normalmap.Sample(sampler_objectshader, ripple.uv1).rg * (1 - ripple.weight0)) - 1) * half2(1, -1) * (0.65h + 0.6h * speed);
			// Faster water breaks into small riffles that run ahead of the ripples, a third layer turned against them
			//	(VoxelSandbox):
			[branch]
			if (speed > 0.1)
			{
				const float2 riffle_uv = water_uv * 4.7;
				const float2 riffle_flow = water_flow * (4.7 * 1.25);
				const LiquidFlow riffle = GetLiquidFlow(float2(riffle_uv.x * 0.6 + riffle_uv.y * 0.8, riffle_uv.y * 0.6 - riffle_uv.x * 0.8),
					float2(riffle_flow.x * 0.6 + riffle_flow.y * 0.8, riffle_flow.y * 0.6 - riffle_flow.x * 0.8));
				bumpColor1 += (2 * (texture_normalmap.Sample(sampler_objectshader, riffle.uv0).rg * riffle.weight0 +
					texture_normalmap.Sample(sampler_objectshader, riffle.uv1).rg * (1 - riffle.weight0)) - 1) * half2(1, -1) * (0.8h * smoothstep(0.1h, 0.6h, speed));
			}
			// A brook is rough by its speed, a river that runs fast more than a slow one, and the wind roughens it a bit too:
			water_chop = 1.3h + 2.2h * speed + 0.6h * water_breeze * water_open * water_gust;
		}
		else
		{
			bumpColor0 = (2 * texture_normalmap.Sample(sampler_objectshader, uv0).rg - 1) * half2(1, -1);
			bumpColor1 = (2 * texture_normalmap.Sample(sampler_objectshader, uv1).rg - 1) * half2(1, -1) * 0.65h;
			// In the wind fine chop runs over it, faster still, turned the other way (VoxelSandbox):
			const half chop_weight = (half)saturate((water_chop - 1.2) * 0.6);
			[branch]
			if (chop_weight > 0)
			{
				const float2 raw_uv2 = water_uv * 5.3 + material.texMulAdd.zw * 8.0;
				const float2 uv2 = float2(raw_uv2.x * 0.6 + raw_uv2.y * 0.8, raw_uv2.y * 0.6 - raw_uv2.x * 0.8);
				bumpColor1 += (2 * texture_normalmap.Sample(sampler_objectshader, uv2).rg - 1) * half2(1, -1) * (0.7h * chop_weight);
			}
		}
	}
	[branch]
	if (camera.texture_waterriples_index >= 0)
	{
		bumpColor2 = bindless_textures_half4[descriptor_index(camera.texture_waterriples_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).rg;
	}
	// The film of a salt flat stays still in any wind; far away the waves fade (the normal map would only flicker), but
	//	less where the water is rough:
	water_chop = min(lerp(water_chop, 1.0h, water_mirror), 4.0h);
	const half water_rough = (half)saturate((water_chop - 1) * 0.5);
	const float water_normal_strength = material.GetNormalMapStrength() * lerp(lerp(0.22, 0.6, water_rough), 1.0, water_wave_fade) * lerp(1.0, 0.06, water_mirror);
	const half2 water_waves = (bumpColor0 + bumpColor1) * water_chop;
	surface.bumpColor = half3((water_waves + bumpColor2) * (1 - ice), 1) * material.GetRefraction();
	surface.N = normalize(lerp(surface.N, mul(normalize(surface.bumpColor), TBN), water_normal_strength));
	// The waves shift what is seen through the water and in it: steeper waves only a little more, with the full chop the
	//	ground of a shallow pond was smeared into pale blots (VoxelSandbox)
	surface.bumpColor.rg *= water_normal_strength * (1 + 0.25 * max(water_chop - 1, 0)) / max(water_chop, 1.0h);
	half ice_opacity = 0;
	const float2 ice_dx = ddx_coarse(camera_offset.xz);
	const float2 ice_dy = ddy_coarse(camera_offset.xz);
	[branch]
	if (ice > 0)
	{
		// Dark clear ice with pale patches, cracks that run down into it, and frost on it:
		const float2 ice_xz = pattern_P.xz;
		const float ice_fade = saturate(1.0 - water_cam_dist / 60.0);
		const float3 ice_V = surface.V;
		const float2 ice_below = ice_xz - ice_V.xz / max(abs(ice_V.y), 0.25) * 0.07;
		const float ice_large = WorldNoise(pattern_P, float3(0.16, 0, 0.16), float3(0, 0.48, 0));
		const float ice_medium = WorldNoise(pattern_P, float3(0.9, 0, 0.9), float3(0, 9.9, 0));
		const float ice_warp = ice_medium * 0.25;
		// Long thin cracks that break off in places, and wide faint ones deeper in the ice:
		const float crack_width = 0.004 + 0.02 * saturate(water_cam_dist / 40.0);
		const float crack_a = IceCracks(ice_xz * (1106 / WORLD_PATTERN_PERIOD) + ice_warp * 0.12, 1106);
		const float crack_b = IceCracks(ice_below * (696 / WORLD_PATTERN_PERIOD) + 31.7 - ice_warp * 0.15, 696);
		const half crack = (half)(ice_fade * ((1 - smoothstep(crack_width * 0.4, crack_width, crack_a)) * 0.55 * saturate(0.55 + ice_medium * 1.6) +
			(1 - smoothstep(0.0, 0.03, crack_b)) * 0.22 * saturate(0.6 - ice_medium * 1.5)));
		const half pale = (half)smoothstep(-0.25, 0.55, ice_large + ice_medium * 0.5);
		// The fine details from the scan, two layers of different size and direction, so that the tiles don't show:
		half3 ice_detail = half3(0.45, 0.25, 0.6);
		[branch]
		if (GetWeather().texture_ice >= 0)
		{
			const float2 ice_uv1 = float2(ice_xz.x * 0.80 - ice_xz.y * 0.60, ice_xz.x * 0.60 + ice_xz.y * 0.80) * 0.19;
			const float2 ice_dx1 = float2(ice_dx.x * 0.80 - ice_dx.y * 0.60, ice_dx.x * 0.60 + ice_dx.y * 0.80) * 0.19;
			const float2 ice_dy1 = float2(ice_dy.x * 0.80 - ice_dy.y * 0.60, ice_dy.x * 0.60 + ice_dy.y * 0.80) * 0.19;
			Texture2D texture_ice = bindless_textures[descriptor_index(GetWeather().texture_ice)];
			const half3 detail0 = (half3)texture_ice.SampleGrad(sampler_aniso_wrap, ice_xz * 0.5, ice_dx * 0.5, ice_dy * 0.5).rgb;
			const half3 detail1 = (half3)texture_ice.SampleGrad(sampler_aniso_wrap, ice_uv1, ice_dx1, ice_dy1).rgb;
			ice_detail = lerp(detail0, detail1, (half)saturate(0.5 + ice_medium * 1.4));
		}
		const half crumbs = smoothstep(0.52, 0.85, ice_detail.r);
		const half bubbles = saturate((ice_detail.b - 0.5) * 2.2);
		const half frost = (half)smoothstep(0.45, 0.95, ice_large * 0.6 + ice_medium * 0.45 + ice_detail.r * 0.8 + 0.1);
		half3 ice_color = lerp(half3(0.030, 0.062, 0.074), half3(0.150, 0.205, 0.225), pale * 0.8);
		ice_color *= 0.75 + 0.6 * ice_detail.r;
		ice_color = lerp(ice_color, half3(0.30, 0.37, 0.39), bubbles * 0.18);
		ice_color = lerp(ice_color, half3(0.46, 0.51, 0.54), saturate(crack + frost * 0.35 + crumbs * 0.85));
		// Snow blown over it while snow lies, in drifts that leave the ice between them free:
		const half drift = (half)(smoothstep(0.1, 0.5, ice_large + ice_medium * 0.35 - 0.1 + (ice_detail.r - 0.45) * 0.5) * saturate(GetWeather().snow_cover * 1.5));
		ice_color = lerp(ice_color, half3(0.50, 0.52, 0.55), drift * 0.9);
		ice_opacity = ice * lerp(lerp(0.80, 0.93, pale), 1.0, saturate(crack + drift + frost * 0.5 + crumbs));
		surface.albedo = lerp(surface.albedo, ice_color, ice);
		if (ice_edge_face)
		{
			surface.albedo = lerp(half3(0.16, 0.30, 0.35), half3(0.52, 0.60, 0.63), (half)saturate(input.atl.x)) * (0.8 + 0.4 * ice_detail.r);
			ice_opacity = 0.92;
		}
		surface.roughness = lerp(surface.roughness, lerp(saturate(0.06 + ice_detail.g * 0.45), 0.75, saturate(frost * 0.35 + drift + crumbs * 0.5)), ice);
		surface.f0 = lerp(surface.f0, lerp(0.045, 0.02, drift), ice);
		surface.N = ice_edge_face ? surface.N : normalize(surface.N + float3(ice_medium, 0, ice_large) * 0.02 * ice * (is_frontface ? 1 : -1));
	}
	// Rough water spreads the glints of the sun and the lights (VoxelSandbox):
	surface.roughness += 0.1h * water_rough * (1 - ice);
	surface.f0 = lerp(surface.f0, 0.5, water_mirror * (1 - ice));
	surface.roughness = lerp(surface.roughness, 0.004, water_mirror * (1 - ice));
	// Recompute Fresnel and reflection vectors from the perturbed wave normal:
	surface.update();

	const bool valid_planar_reflection =
		camera.texture_reflection_index >= 0 &&
		is_frontface &&
		camera.reflection_plane.y > 0.5 &&
		abs(dot(float4(surface.P, 1), camera.reflection_plane)) < 0.2 &&
		dot(float4(camera.position, 1), camera.reflection_plane) > 0;
	[branch]
	if (valid_planar_reflection)
	{
		//REFLECTION
		float4 reflectionUV = mul(camera.reflection_view_projection, float4(surface.P, 1));
		reflectionUV.xy /= max(abs(reflectionUV.w), 1e-4) * (reflectionUV.w < 0 ? -1.0 : 1.0);
		// Rough water draws the reflection out into streaks toward the viewer: the waves tilt it most along the view
		//	(VoxelSandbox)
		const float2 water_view_xz = -surface.V.xz / max(length(surface.V.xz), 1e-4);
		const float water_streak = dot(surface.N.xz, water_view_xz) * 0.06 * water_rough * (1 - ice);
		reflectionUV.xy = clamp(clipspace_to_uv(reflectionUV.xy) + surface.bumpColor.rg * (1 + 0.8 * water_rough) + float2(0, water_streak), 0.001, 0.999);
		half3 reflectiveColor = bindless_textures_half4[descriptor_index(camera.texture_reflection_index)].SampleLevel(sampler_linear_mirror, reflectionUV.xy, 0).rgb;
		[branch]
		if (camera.texture_reflection_depth_index >= 0)
		{
			float reflectiveDepth = bindless_textures[descriptor_index(camera.texture_reflection_depth_index)].SampleLevel(sampler_point_clamp, reflectionUV.xy, 0).r;
			if (reflectiveDepth > 0)
			{
				float3 reflectivePosition = reconstruct_position(reflectionUV.xy, reflectiveDepth, camera.reflection_inverse_view_projection);
				float4 water_plane = camera.reflection_plane;
				float water_depth = max(0.0, -dot(float4(reflectivePosition, 1), water_plane));
				reflectiveColor.rgb = lerp(color.rgb, reflectiveColor.rgb, saturate(exp(-water_depth * color.a)));
			}
		}
		lighting.indirect.specular += reflectiveColor * surface.F * (1 - ice * saturate(surface.roughness * 1.3));
	}
	else
	{
		// Without matching planar reflections (different water elevations, or underwater),
		// start from the global sky cubemap and layer fast per-eye SSR of trees, banks, and cliffs:
		half3 water_refl = EnvironmentReflection_Global(surface);
		[branch]
		if (is_frontface && camera.texture_refraction_index >= 0 && surface.roughness < 0.4)
		{
			const float surface_lin_depth = compute_lineardepth(input.pos.z);
			float3 refl_dir = normalize(lerp(reflect(-surface.V, surface.facenormal), (float3)surface.R, 0.32));
			refl_dir.y = max(refl_dir.y, 0.01);

			bool ssr_hit = false;
			float t_lo = 0.0;
			float t_hi = 0.0;
			float2 hit_uv = 0.0;

			// The mirror of a salt flat reaches to the horizon: after the near steps the ray goes on in steps that grow by a
			//	third, to about 3 km (mountains, islands in the sky)
			const int ssr_steps = water_mirror > 0.5 ? 28 : 14;
			[loop]
			for (int i = 1; i <= ssr_steps; ++i)
			{
				const float fi = float(i);
				const float prev_fi = fi - 1.0;
				const float cur_t = i > 14 ? 53.9 * pow(1.33, fi - 14.0) : 0.25 * fi * fi + 0.35 * fi;
				const float prev_t = i > 15 ? 53.9 * pow(1.33, prev_fi - 14.0) : 0.25 * prev_fi * prev_fi + 0.35 * prev_fi;
				const float step_len = cur_t - prev_t;

				const float3 sample_pos = surface.P + refl_dir * cur_t;
				float4 clip = mul(camera.view_projection, float4(sample_pos, 1));
				if (clip.w <= 1e-4)
					break;
				clip.xyz /= clip.w;
				const float2 uv = clipspace_to_uv(clip.xy);
				if (any(uv < 0.0) || any(uv > 1.0))
					break;

				const float scene_depth = texture_depth.SampleLevel(sampler_point_clamp, uv, 0);
				if (scene_depth > 0.0 && scene_depth > clip.z)
				{
					const float scene_lin = compute_lineardepth(scene_depth);
					const float ray_lin = compute_lineardepth(clip.z);
					if (scene_lin > surface_lin_depth + 0.05 && (ray_lin - scene_lin) < max(1.4, step_len * 2.2))
					{
						ssr_hit = true;
						t_lo = prev_t;
						t_hi = cur_t;
						hit_uv = uv;
						break;
					}
				}
			}

			if (ssr_hit)
			{
				const int ssr_refine = water_mirror > 0.5 ? 7 : 3;
				[loop]
				for (int j = 0; j < ssr_refine; ++j)
				{
					const float mid_t = 0.5 * (t_lo + t_hi);
					const float3 mid_pos = surface.P + refl_dir * mid_t;
					float4 mid_clip = mul(camera.view_projection, float4(mid_pos, 1));
					if (mid_clip.w <= 1e-4)
						break;
					mid_clip.xyz /= mid_clip.w;
					const float2 mid_uv = clipspace_to_uv(mid_clip.xy);
					if (any(mid_uv < 0.0) || any(mid_uv > 1.0))
						break;
					const float mid_scene = texture_depth.SampleLevel(sampler_point_clamp, mid_uv, 0);
					const float mid_scene_lin = compute_lineardepth(mid_scene);
					if (mid_scene > 0.0 && mid_scene > mid_clip.z && mid_scene_lin > surface_lin_depth + 0.05)
					{
						t_hi = mid_t;
						hit_uv = mid_uv;
					}
					else
					{
						t_lo = mid_t;
					}
				}

				const float edge_dist = min(min(hit_uv.x, 1.0 - hit_uv.x), min(hit_uv.y, 1.0 - hit_uv.y));
				const half border_fade = (half)smoothstep(0.0, 0.10, edge_dist);
				const half dist_fade = max((half)smoothstep(54.0, 28.0, t_hi), water_mirror);
				const half ssr_weight = border_fade * dist_fade * (1 - ice * saturate(surface.roughness * 2));
				const half3 ssr_color = bindless_textures_half4[descriptor_index(camera.texture_refraction_index)].SampleLevel(sampler_linear_clamp, hit_uv, 0).rgb;
				water_refl = lerp(water_refl, ssr_color * surface.F, ssr_weight);
			}
		}
		lighting.indirect.specular += water_refl;
	}
#endif // WATER



#ifdef TRANSPARENT
	surface.transmission = lerp(material.GetTransmission(), 1, material.GetCloak());
	
	[branch]
	if (surface.transmission > 0)
	{
#ifdef OBJECTSHADER_USE_UVSETS
		[branch]
		if (material.textures[TRANSMISSIONMAP].IsValid())
		{
			half transmissionMap = (half)material.textures[TRANSMISSIONMAP].Sample(sampler_objectshader, uvsets).r;
			surface.transmission *= transmissionMap;
		}
#endif // OBJECTSHADER_USE_UVSETS

		[branch]
		if (camera.texture_refraction_index >= 0)
		{
			Texture2D<half4> texture_refraction = bindless_textures_half4[descriptor_index(camera.texture_refraction_index)];
			float2 size;
			float mipLevels;
			texture_refraction.GetDimensions(0, size.x, size.y, mipLevels);
			const float2 normal2D = mul((float3x3)camera.view, surface.N.xyz).xy;
			float2 perturbatedRefrTexCoords = ScreenCoord.xy + normal2D * lerp(material.GetRefraction(), 0.1, material.GetCloak());
			float mip = (material.IsOreOverlay() ? 0.04 : lerp(surface.roughness, 0.1, material.GetCloak())) * mipLevels;
#if defined(CLEARCOAT) && defined(OBJECTSHADER_USE_UVSETS)
			[branch]
			if (refraction_thickness > 0 && camera.texture_depth_index >= 0)
			{
				const float2 uv = ScreenCoord.xy;
				perturbatedRefrTexCoords = uv;
				const float ior = f16tof32(material.userdata.w >> 16u);
				const float3 normal = normalize(lerp(surface.facenormal, surface.N, 0.12));
				const float3 bent = refract(-surface.V, normal, rcp(ior));
				const float ray_length = refraction_thickness / max(-dot(bent, normal), 0.4);
				const float4 clip = mul(camera.view_projection, float4(surface.P + bent * ray_length, 1));
				if (clip.w > 1e-4)
				{
					float2 offset = clipspace_to_uv(clip.xy / clip.w) - uv;
					offset *= min(1.0, material.GetRefraction() / max(length(offset), 1e-5));
					// The voxel bevel bends the reflection, but must not smear the background
					// across narrow chamfer triangles or opaque neighbors.
					offset *= ice_edge_weight;
					const float2 candidate = uv + offset;
					if (all(candidate > 0) && all(candidate < 1))
					{
						const float foreground = texture_depth.SampleLevel(sampler_point_clamp, candidate, 0);
						const float gap = compute_lineardepth(foreground) - compute_lineardepth(input.pos.z);
						const float visible = foreground == 0 ? 1 : smoothstep(0.015, 0.10, gap);
						perturbatedRefrTexCoords += offset * visible;
					}
				}
			}
#endif // CLEARCOAT && OBJECTSHADER_USE_UVSETS
			half3 refraction_tint = lerp(surface.albedo, 1, material.GetCloak());
#if defined(CLEARCOAT) && defined(OBJECTSHADER_USE_UVSETS)
			if (refraction_thickness > 0)
			{
				// Ice and amber: what lies behind keeps its brightness and takes the hue of the material. Multiplied with
				//	the albedo it was as dark and as patterned as the block itself, which looked opaque, and blurred with
				//	the roughness of the clouded inside nothing behind it could be made out:
				const half3 hue = surface.albedo / max(max(surface.albedo.r, max(surface.albedo.g, surface.albedo.b)), 0.001);
				refraction_tint = lerp(1, hue, 0.75);
				mip *= 0.3;
			}
#endif // CLEARCOAT && OBJECTSHADER_USE_UVSETS
			float chromatic = (material.IsOreOverlay() ? (material.GetChromaticAberration() * 0.38) : material.GetChromaticAberration()) / size;
			half refractiveColorR = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords + float2(1, 1) * chromatic, mip).r;
			half refractiveColorG = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords + float2(0, 0) * chromatic, mip).g;
			half refractiveColorB = texture_refraction.SampleLevel(sampler_linear_clamp, perturbatedRefrTexCoords - float2(1, 1) * chromatic, mip).b;
			half3 refractiveColor = half3(refractiveColorR, refractiveColorG, refractiveColorB);
			surface.refraction.rgb = refraction_tint * refractiveColor.rgb;
			surface.refraction.a = surface.transmission;
		}
	}
#endif // TRANSPARENT


#ifdef OBJECTSHADER_USE_COMMON
	LightMapping(meshinstance.lightmap, input.atl, lighting, surface);

	// The light of glowing blocks (MaterialComponent::SetBlockLight()): the level in the vertex, linear from block to block,
	//	gets the falloff of a light here, each level 75 % of the one above, and 0 at level 0. Added to the direct light, so the
	//	ambient occlusion (the sky visibility of the voxel world) doesn't take it away in caves:
	[branch]
	if (input.ao_wet.z > 0)
	{
		static const half levels = 15;
		static const half falloff = 0.75; // per level
		static const half floor_light = 0.0134; // pow(falloff, levels)
		const half intensity = saturate(((half)pow(falloff, levels * (1 - input.ao_wet.z)) - floor_light) / (1 - floor_light));
		lighting.direct.diffuse += (half3)GetWeather().block_light_color.rgb * intensity * PI;
	}
#endif // OBJECTSHADER_USE_COMMON

#ifdef PLANARREFLECTION
	lighting.indirect.specular += PlanarReflection(surface, surface.bumpColor.rg) * surface.F;
#endif

#ifdef TILEDFORWARD
#ifdef OBJECTSHADER_USE_COMMON
	const half3 diffuse_before_lights = lighting.direct.diffuse;
#endif // OBJECTSHADER_USE_COMMON
	TiledLighting(surface, lighting, flat_tile_index, camera);
#ifdef OBJECTSHADER_USE_COMMON
	lighting.indirect.specular *= input.sky_tint; // (the sky that the environment probe mirrors)
#ifdef OBJECTSHADER_ORE_OVERLAY
	if (ore_direct_shadow < 0.999h)
	{
		lighting.direct.diffuse = diffuse_before_lights + (lighting.direct.diffuse - diffuse_before_lights) * ore_direct_shadow;
		lighting.direct.specular *= ore_direct_shadow;
	}
#endif // OBJECTSHADER_ORE_OVERLAY
	// The points on the snow flash with the light that falls on it:
	lighting.direct.specular += snow_glitter * lighting.direct.diffuse;

	// The caustics of the water: the direct light of the sun and lamps is gathered into wandering lines (brighter on them,
	//	darker between them), only where it reaches, so not in the shadows, fading out cleanly with distance:
	[branch]
	if (caustics_weight > 0)
	{
		const half caustics_fade = (half)saturate(1.0 - (distance(surface.P, camera.position) - 12.0) / 28.0);
		if (caustics_fade > 0.001h)
		{
			const half caustics = WaterCaustics(pattern_P.xz + surface.P.y * 0.25, GetTime());
			lighting.direct.diffuse += (lighting.direct.diffuse - diffuse_before_lights) * caustics_weight * caustics_fade * (caustics * 2.1 - 0.25);
		}
	}
#endif // OBJECTSHADER_USE_COMMON
#endif // TILEDFORWARD


#ifndef WATER
#ifndef ENVMAPRENDERING
#ifndef TRANSPARENT
#ifndef CARTOON
	[branch]
	if (camera.texture_ssr_index >= 0)
	{
		half4 ssr = bindless_textures_half4[descriptor_index(camera.texture_ssr_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0);
		lighting.indirect.specular = lerp(lighting.indirect.specular, ssr.rgb * surface.F, ssr.a);
	}
	[branch]
	if (camera.texture_ssgi_index >= 0)
	{
		surface.ssgi = bindless_textures_half4[descriptor_index(camera.texture_ssgi_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).rgb;
	}
	[branch]
	if (camera.texture_ao_index >= 0)
	{
		surface.occlusion *= bindless_textures_half4[descriptor_index(camera.texture_ao_index)].SampleLevel(sampler_linear_clamp, ScreenCoord, 0).r;
	}
#endif // CARTOON
#endif // TRANSPARENT
#endif // ENVMAPRENDERING
#endif // WATER

#ifdef OBJECTSHADER_ORE_OVERLAY
	[branch]
	if (any(ore_gem_fire_unit))
	{
		const half3 sky_raw = (GetZenithColor() * 0.55h + GetHorizonColor() * 0.35h + lighting.indirect.diffuse * GetGIBoost() * 1.5h) * surface.occlusion;
		const half sky_lum = dot(sky_raw, half3(0.299h, 0.587h, 0.114h));
		const half3 sky_rad = lerp(sky_raw, sky_lum.xxx, 0.65h);
		const half3 direct_rad = lighting.direct.diffuse * (1.0h / PI);
		const half3 gem_incident = direct_rad + sky_rad + half3(0.010h, 0.013h, 0.018h);
		lighting.direct.specular += ore_gem_fire_unit * gem_incident * (1.0h - surface.F * 0.50h);
	}
	[branch]
	if (ore_noble_mask > 0.001h)
	{
		// True directional metallic environment reflection (R = reflect(-V, N)) + high-contrast sun facet flashes
		//	for native Gold, Silver, and Platinum nuggets (NO flat diffuse flood; downward facets stay deep bronze/gunmetal
		//	while sky- & sun-aligned facets blaze with crisp metallic brilliance):
		const float3 R_m = reflect(-surface.V, surface.N);
		const float up_refl = saturate(R_m.y * 1.20 + 0.20);
		const float hor_refl = pow(1.0 - abs(R_m.y), 2.6);
		const half3 f0_m = ore_noble_f0;
		const half3 f0_deep = f0_m * f0_m;
		const half3 sun_irrad = lighting.direct.diffuse * (1.0h / PI);
		const half3 sky_unocc = GetZenithColor() * 0.55h + GetHorizonColor() * 0.55h + lighting.indirect.diffuse * GetGIBoost();
		const half3 sky_base = sky_unocc * lerp(1.0h, surface.occlusion, 0.60h);
		const half3 env_metal = f0_m * sky_base * (half)(0.16 + 1.48 * up_refl + 0.85 * hor_refl)
			+ f0_deep * (sun_irrad * 0.20h + sky_base * 0.22h) * (half)(1.0 - up_refl * 0.65);
		lighting.indirect.specular = lerp(lighting.indirect.specular, max(lighting.indirect.specular, env_metal), ore_noble_mask);

		const float3 L_s = normalize((float3)GetSunDirection());
		const float3 H_s = normalize(L_s + surface.V);
		const float NdotH = saturate(dot(surface.N, H_s));
		const float NdotL_facet = saturate(dot(surface.N, L_s));
		const float facet_flash = (pow(NdotH, 9.0) * 0.85 + pow(NdotH, 46.0) * 4.20 + pow(NdotH, 200.0) * 11.0) * NdotL_facet;
		const half3 flash_col = lerp(f0_m, half3(1.0h, 0.99h, 0.94h), (half)saturate(pow(NdotH, 48.0) * 0.72));
		lighting.direct.specular += flash_col * (sun_irrad + sky_base * 0.28h) * (half)facet_flash * ore_noble_mask * ore_direct_shadow;
		if (ore_noble_glint > 0.001h)
		{
			lighting.direct.specular += lerp(f0_m, half3(1.0h, 0.99h, 0.95h), 0.60h) * (sun_irrad + sky_base * 0.45h) * (ore_noble_glint * 3.4h) * ore_direct_shadow;
		}
	}
#endif // OBJECTSHADER_ORE_OVERLAY

#if defined(TRANSPARENT) && defined(CLEARCOAT) && !defined(PREPASS) && !defined(ENVMAPRENDERING)
	[branch]
	if (material.IsOreOverlay())
	{
		// Transparent clearcoat crystal item (Diamant_Geschliffen.vitem): keeps full clear transmission and visible
		//	internal carbon imperfections while adding crisp object-space pavilion TIR and RGB Cauchy prism fire on facets
		float3 P_obj = surface.P * 3.0;
		float3x3 R_w2obj = float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1);
#ifdef OBJECTSHADER_USE_INSTANCEINDEX
		const float4x4 M_inst = meshinstance.transformRaw.GetMatrix();
		const float3 c0 = float3(M_inst[0].x, M_inst[1].x, M_inst[2].x);
		const float3 c1 = float3(M_inst[0].y, M_inst[1].y, M_inst[2].y);
		const float3 c2 = float3(M_inst[0].z, M_inst[1].z, M_inst[2].z);
		const float l0_sq = dot(c0, c0);
		const float l1_sq = dot(c1, c1);
		const float l2_sq = dot(c2, c2);
		if (l0_sq > 1e-8 && l1_sq > 1e-8 && l2_sq > 1e-8)
		{
			const float3 dp = surface.P - float3(M_inst[0].w, M_inst[1].w, M_inst[2].w);
			const float inv_s0 = rsqrt(l0_sq);
			const float inv_s1 = rsqrt(l1_sq);
			const float inv_s2 = rsqrt(l2_sq);
			R_w2obj = float3x3(c0 * inv_s0, c1 * inv_s1, c2 * inv_s2);
			P_obj = float3(dot(dp, c0) * (inv_s0 * inv_s0), dot(dp, c1) * (inv_s1 * inv_s1), dot(dp, c2) * (inv_s2 * inv_s2));
		}
#endif // OBJECTSHADER_USE_INSTANCEINDEX
		const uint seed_u = OreWangHash(4370u ^ 0x517cc1b7u);
		const float3x3 R_w2c = mul(OreGemRotMatrix(seed_u), R_w2obj);
		const float3 q_loc = P_obj * 2.85;
		const float3 Vin_G = normalize(refract(-surface.V, surface.clearcoat.N, 1.0 / 2.42));
		const float3 q_rear = q_loc * 0.85 + mul(R_w2c, Vin_G) * 1.15;
		const float3 sg_rear = float3(q_rear.x >= 0.0 ? 1.0 : -1.0, q_rear.y >= 0.0 ? 1.0 : -1.0, q_rear.z >= 0.0 ? 1.0 : -1.0);
		const float3 Npav_world = normalize(mul(transpose(R_w2c), sg_rear * 0.57735027));

		const half4 fire = EvalOreGemInternalFire(
			surface.V, surface.clearcoat.N, Npav_world, q_loc, 0.70, R_w2c, (float3)GetSunDirection()
		);
		const half3 prism_flashes = max(fire.rgb - 0.25h, 0.0h);
		const half3 sky_raw = (GetZenithColor() * 0.50h + GetHorizonColor() * 0.35h + lighting.indirect.diffuse * GetGIBoost()) * surface.occlusion;
		const half sky_lum = dot(sky_raw, half3(0.299h, 0.587h, 0.114h));
		const half3 incident = lighting.direct.diffuse * (1.0h / PI) + lerp(sky_raw, sky_lum.xxx, 0.65h);
		lighting.direct.specular += prism_flashes * incident * 0.32h;
	}
#endif // TRANSPARENT && CLEARCOAT

#ifdef WATER
	[branch]
	if (camera.texture_refraction_index >= 0)
	{
		// Water refraction and Beer-Lambert optical absorption using outward surface plane and true path length:
		// The plane of the face from the normal of the vertices (VoxelSandbox): the corners of a sloping surface of water need
		//	not lie in a plane, the two triangles of a quad then had different planes and one of them looked deep and dark
		const float3 water_face_normal = normalize(input.nor);
		const float3 water_out_normal = is_frontface ? water_face_normal : -water_face_normal;
		const float4 water_plane = valid_planar_reflection ? camera.reflection_plane : float4(water_out_normal, -dot(surface.P, water_out_normal));
		const bool camera_in_water = dot(float4(camera.position, 1), water_plane) < 0;
		Texture2D<half4> texture_refraction = bindless_textures_half4[descriptor_index(camera.texture_refraction_index)];

		// Unperturbed depth directly beneath this water pixel anchors shoreline contact feather & foam in both stereo eyes:
		const float center_depth = texture_depth.SampleLevel(sampler_point_clamp, ScreenCoord.xy, 0);
		const float3 center_pos = reconstruct_position(ScreenCoord.xy, center_depth);
		float shore_depth = (center_depth > 0.0) ? -dot(float4(center_pos, 1), water_plane) : 8.0;
		if (camera_in_water)
			shore_depth = (center_depth > 0.0) ? -shore_depth : water_cam_dist;
		shore_depth = max(0.0, shore_depth);

		float2 refraction_uv = clamp(ScreenCoord.xy + surface.bumpColor.rg, 0.001, 0.999);
		float refraction_depth = find_max_depth(refraction_uv, 2, 2);
		float3 refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		float water_depth = (refraction_depth > 0.0) ? -dot(float4(refraction_position, 1), water_plane) : 8.0;
		if (camera_in_water)
			water_depth = (refraction_depth > 0.0) ? -water_depth : water_cam_dist;

		if (water_depth <= 0)
		{
			// Above water, fill shoreline holes cleanly with unperturbed background
			refraction_uv = ScreenCoord.xy;
		}
		else if (camera_in_water)
		{
			refraction_uv = clamp(ScreenCoord.xy + surface.bumpColor.rg * saturate(1.0 - exp(-water_depth * 2.2)), 0.001, 0.999);
		}
		else
		{
			refraction_uv = clamp(ScreenCoord.xy + surface.bumpColor.rg * saturate(1.0 - exp(-min(water_depth, shore_depth) * 2.8)), 0.001, 0.999);
		}

		surface.refraction.rgb = (half3)texture_refraction.SampleLevel(sampler_linear_mirror, refraction_uv, 0).rgb;
		refraction_depth = texture_depth.SampleLevel(sampler_point_clamp, refraction_uv, 0);
		refraction_position = reconstruct_position(refraction_uv, refraction_depth);
		float water_depth_sample = (refraction_depth > 0.0) ? -dot(float4(refraction_position, 1), water_plane) : 8.0;
		if (camera_in_water)
			water_depth_sample = (refraction_depth > 0.0) ? -water_depth_sample : water_cam_dist;
		water_depth = max(0.0, max(water_depth, water_depth_sample));

		const float raw_ray_depth = camera_in_water ? water_cam_dist : (refraction_depth > 0.0 ? distance(refraction_position, surface.P) : 48.0);
		float ray_depth = max(water_depth, min(raw_ray_depth, 48.0));
		// A side of the water (a fall, the curtain at a step, a column from an island) is a sheet of a block or two with air
		//	behind it, not water all the way to the ground behind (VoxelSandbox):
		if (water_side && !camera_in_water)
		{
			ray_depth = min(ray_depth, 0.8);
		}
		// and water that runs is shallow: a brook, the steps and the curtain of a fall, a river of a few blocks
		else if (water_runs && !camera_in_water)
		{
			ray_depth = min(ray_depth, 2.5);
		}

		float waterfog = saturate(exp(-ray_depth * color.a));
		float3 transmittance = saturate(exp(-ray_depth * surface.extinction * color.a));
		surface.refraction.a = waterfog;
		surface.refraction.rgb *= transmittance;
		surface.refraction.rgb *= lerp((half3)1, half3(0.46, 0.52, 0.58), water_mirror);

		if (!is_frontface || camera_in_water)
		{
			// Underwater Snell's window (critical angle water->air ~48.6 deg -> cos_c = 0.6614)
			const half snell = smoothstep(0.60h, 0.72h, surface.NdotV);
			surface.F = lerp(half3(1.0h, 1.0h, 1.0h), max(surface.F, (half3)0.04h), snell);
			const half3 tir_tint = surface.albedo * max(lighting.indirect.diffuse, (half3)0.12h);
			lighting.indirect.specular += tir_tint * (1.0h - snell);
		}
		else
		{
			// Soft shoreline contact feather and subtle animated foam anchored on unperturbed shoreline depth
			const half water_edge_fade = lerp((half)smoothstep(0.0, 0.18, shore_depth), 1, ice);
			lighting.direct.specular *= water_edge_fade;
			lighting.indirect.specular *= water_edge_fade;
			surface.F *= water_edge_fade;

			// Foam on the shore only where waves run in, with the wind or the current: almost none on calm water, none on
			//	the film of a salt flat. It lies in loose lacy patches that come and go (noise that changes with the time),
			//	its edge reaches out and back with them, not in rows of waves (VoxelSandbox):
			const half foam_strength = (half)saturate(water_rough * 1.4 + water_flow_speed * 0.8) * (1 - water_mirror) * (1 - ice);
			half water_shore_foam = 0;
			[branch]
			if (foam_strength > 0.02 && shore_depth < 0.45)
			{
				const float foam_time = GetTime();
				const float foam_large = WorldNoise(pattern_P, float3(1.6, 0, 1.6), float3(0, foam_time * 0.22, 0));
				const float foam_fine = WorldNoise(pattern_P, float3(6.5, 0, 6.5), float3(0, foam_time * 0.55 + 17.0, 0));
				const float foam_reach = (0.05 + 0.3 * foam_strength) * (0.65 + 0.5 * foam_large); // meters of depth
				const float foam_band = smoothstep(foam_reach, 0.01, shore_depth) * smoothstep(0.0, 0.02, shore_depth);
				const float foam_lace = smoothstep(-0.2, 0.4, foam_fine + 0.5 * foam_large);
				water_shore_foam = (half)(foam_band * foam_lace * (0.25 + 0.45 * foam_strength)) * foam_strength;
			}
			surface.albedo = lerp(surface.albedo, half3(0.84h, 0.90h, 0.92h), water_shore_foam);
			surface.refraction.a *= (1.0h - water_shore_foam);
			// Whitecaps where strong gusts blow over open water, on the steep fronts of the waves (VoxelSandbox):
			const float2 water_wind_dir = water_wind.direction.xz / max(length(water_wind.direction.xz), 1e-4);
			const half whitecap = (half)(saturate((water_breeze - 0.45) * 2.5) * water_gust * water_open * (1 - water_mirror) *
				smoothstep(1.2, 2.2, abs(dot((float2)water_waves, water_wind_dir))) * 0.65) * (1 - ice);
			// and white water where a brook or a river runs fast:
			const half white_water = (half)(smoothstep(0.55, 1.0, water_flow_speed) * smoothstep(1.6, 3.0, length((float2)water_waves)) * 0.55) * (1 - ice);
			// and falling water is white with air, in streaks that run down with it (VoxelSandbox):
			half falling_white = 0;
			[branch]
			if (water_side && water_flow_speed > 0.3)
			{
				const float3 fall_P = float3(pattern_P.x + pattern_P.z, pattern_P.y, 0);
				const float fall_time = GetTime();
				const float streak = WorldNoise(fall_P, float3(5.0, 0.9, 0), float3(0, fall_time * 2.2, 3.1));
				const float churn = WorldNoise(fall_P, float3(2.1, 2.4, 0), float3(0, fall_time * 3.0, 9.7));
				falling_white = (half)(smoothstep(0.3, 0.9, water_flow_speed) * saturate(0.45 + 0.9 * streak + 0.5 * churn) * 0.8) * (1 - ice);
			}
			const half water_foam = max(max(whitecap, white_water), falling_white);
			surface.albedo = lerp(surface.albedo, half3(0.80h, 0.85h, 0.87h), water_foam);
			surface.refraction.a *= (1.0h - water_foam);
		}
		surface.refraction.a *= 1 - ice_opacity;
		color.a = 1;
	}
#endif // WATER

	ApplyLighting(surface, lighting, color);


#ifdef OBJECTSHADER_USE_INSTANCEINDEX
	half4 rimHighlight = meshinstance.GetRimHighlight();
	color.rgb += rimHighlight.rgb * pow(1 - surface.NdotV, rimHighlight.w);
#endif // OBJECTSHADER_USE_INSTANCEINDEX


#ifdef UNLIT
	color = surface.baseColor;
#endif // UNLIT

#ifdef INTERIORMAPPING
	surface.baseColor.rgb += surface.emissiveColor;
	color = surface.baseColor * InteriorMapping(surface.P, surface.N, surface.V, material, meshinstance);
#endif // INTERIORMAPPING


// Transparent objects has been rendered separately from opaque, so let's apply it now.
// Must also be applied before fog since fog is layered over.
#if defined(TRANSPARENT) || defined(ENVMAPRENDERING)
	ApplyAerialPerspective(ScreenCoord, surface.P, color);
#endif // defined(TRANSPARENT) || defined(ENVMAPRENDERING)


	ApplyFog(dist, surface.V, color);

	color.rgb = mul(saturationMatrix(material.GetSaturation()), color.rgb);

	color = saturateMediump(color);

	half alphatest = material.GetAlphaTest() + meshinstance.GetAlphaTest();
	if (material.IsThinSurface())
	{
		// Material density changes smoothly, independently of mesh LOD. Instance
		// alpha/dithering still controls visibility of the whole object.
		alphatest = FoliageAlphaTest(material.GetAlphaTest(), dist) + meshinstance.GetAlphaTest();
	}

	half dithering = 0;
#ifndef DISABLE_ALPHATEST
#ifndef TRANSPARENT
#ifndef ENVMAPRENDERING
#ifdef OBJECTSHADER_USE_DITHERING
	dithering = input.GetDither();
#endif // OBJECTSHADER_USE_DITHERING
#endif // DISABLE_ALPHATEST
#endif // TRANSPARENT
#endif // ENVMAPRENDERING

#ifndef DISABLE_ALPHATEST
	coverage = AlphaToCoverage(color.a, alphatest, dithering, input.pos); // opaque soft alpha test (MSAA, temporal AA support)
#endif // DISABLE_ALPHATEST

#ifdef ENVMAPRENDERING
	color = clamp(color, 0, 1000); // don't allow very large values in envmap, because it could cause filtering to blow up
#endif // ENVMAPRENDERING
	
	// end point:
#ifdef PREPASS
#ifndef DEPTHONLY
	return input.primitiveID;
#endif // DEPTHONLY
#else
	return color;
#endif // PREPASS
}


#endif // OBJECTSHADER_COMPILE_PS



#endif // WI_OBJECTSHADER_HF

