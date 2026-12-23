#include "wiRenderPath3D.h"
#include "wiRenderer.h"
#include "wiImage.h"
#include "wiHelper.h"
#include "wiTextureHelper.h"
#include "wiProfiler.h"

using namespace wi::graphics;
using namespace wi::enums;
using namespace wi::scene;
using namespace wi::ecs;

namespace wi
{
	static constexpr float foreground_depth_range = 0.01f;

	void RenderPath3D::DeleteGPUResources()
	{
		rtMain = {};
		rtMain_render = {};
		rtPrimitiveID = {};
		rtPrimitiveID_render = {};
		rtVelocity = {};
		rtReflection = {};
		rtReflection_render = {};
		stereo_rtReflection = {};
		stereo_rtReflection_render = {};
		stereo_depthBuffer_Reflection_render = {};
		rtRaytracedDiffuse = {};
		rtSSR = {};
		rtSceneCopy = {};
		rtSceneCopy_tmp = {};
		rtWaterRipple = {};
		rtParticleDistortion_render = {};
		rtParticleDistortion = {};
		rtVolumetricLights = {};
		rtBloom = {};
		rtBloom_tmp = {};
		rtAO = {};
		rtShadow = {};
		rtSun[0] = {};
		rtSun[1] = {};
		rtSun[2] = {};
		rtSun_resolved = {};
		rtGUIBlurredBackground[0] = {};
		rtGUIBlurredBackground[1] = {};
		rtGUIBlurredBackground[2] = {};
		rtShadingRate = {};
		rtFSR[0] = {};
		rtFSR[1] = {};
		rtOutlineSource = {};

		rtPostprocess = {};

		depthBuffer_Main = {};
		depthBuffer_Copy = {};
		depthBuffer_Copy1 = {};
		depthBuffer_Reflection = {};
		depthBuffer_Reflection_render = {};
		reprojectedDepth = {};

		debugUAV = {};
		tiledLightResources = {};
		tiledLightResources_planarReflection = {};
		luminanceResources = {};
		ssaoResources = {};
		msaoResources = {};
		rtaoResources = {};
		rtdiffuseResources = {};
		rtreflectionResources = {};
		ssrResources = {};
		rtshadowResources = {};
		screenspaceshadowResources = {};
		depthoffieldResources = {};
		motionblurResources = {};
		aerialperspectiveResources = {};
		aerialperspectiveResources_reflection = {};
		volumetriccloudResources = {};
		bloomResources = {};
		surfelGIResources = {};
		temporalAAResources = {};
		visibilityResources = {};
		fsr2Resources = {};
		vxgiResources = {};
		meshblendResources = {};

		aliasingAllocation = {};

		offset_rtPostprocess = 0;
		offset_rtPrimitiveID = 0;
		offset_rtSceneCopy = 0;
		offset_rtParticleDistortion = 0;
		offset_rtWaterRipple = 0;
		offset_rtAO = 0;

		RenderPath2D::DeleteGPUResources();
	}

	// Visibility can't be copied by default because it has atomic members:
	static void CopyVisibility(wi::renderer::Visibility& dst, const wi::renderer::Visibility& src)
	{
		dst.layerMask = src.layerMask;
		dst.scene = src.scene;
		dst.camera = src.camera;
		dst.flags = src.flags;
		dst.frustum = src.frustum;
		dst.visibleObjects = src.visibleObjects;
		dst.visibleDecals = src.visibleDecals;
		dst.visibleEnvProbes = src.visibleEnvProbes;
		dst.visibleEmitters = src.visibleEmitters;
		dst.visibleHairs = src.visibleHairs;
		dst.visibleLights = src.visibleLights;
		dst.visibleColliders = src.visibleColliders;
		dst.shadow_packer = src.shadow_packer;
		dst.visibleLightShadowRects = src.visibleLightShadowRects;
		dst.object_counter.store(src.object_counter.load());
		dst.light_counter.store(src.light_counter.load());
		dst.meshlet_counter.store(src.meshlet_counter.load());
		dst.planar_reflection_visible = src.planar_reflection_visible;
		dst.closest_ref = src.closest_ref;
		dst.reflectionPlane = src.reflectionPlane;
		dst.volumetriclight_request.store(src.volumetriclight_request.load());
		dst.transparents_visible.store(src.transparents_visible.load());
		dst.mesh_blend_visible.store(src.mesh_blend_visible.load());
		dst.foreground_object_visible.store(src.foreground_object_visible.load());
	}

	void RenderPath3D::SetStereoSecondary(RenderPath3D* secondary)
	{
		if (stereo_secondary == secondary)
			return;
		if (stereo_secondary != nullptr)
		{
			stereo_secondary->stereo_primary = nullptr;
			stereo_secondary->current_buffersize = {}; // resources will be recreated
		}
		stereo_secondary = secondary;
		if (secondary != nullptr)
		{
			secondary->stereo_primary = this;
			secondary->current_buffersize = {}; // resources will be recreated
		}
		current_buffersize = {}; // resources will be recreated
	}
	bool RenderPath3D::IsStereoPrimary() const
	{
		return stereo_secondary != nullptr && wi::graphics::GetDevice()->CheckCapability(GraphicsDeviceCapability::STEREO_RENDERPASS);
	}
	bool RenderPath3D::IsStereoSecondary() const
	{
		return stereo_primary != nullptr && wi::graphics::GetDevice()->CheckCapability(GraphicsDeviceCapability::STEREO_RENDERPASS);
	}
	bool RenderPath3D::IsOcclusionCullingActive() const
	{
		// The occlusion queries are rendered from one eye, so objects that are only visible for the other eye would disappear in stereo mode:
		return getOcclusionCullingEnabled() && !IsStereoPrimary() && !IsStereoSecondary();
	}
	void RenderPath3D::BindCameraCB_Eye(CommandList cmd) const
	{
		wi::renderer::BindCameraCB(
			*camera,
			camera_previous,
			camera_reflection,
			cmd
		);
	}
	void RenderPath3D::BindCameraCB_Shared(CommandList cmd) const
	{
		if (IsStereoPrimary() && stereo_culling_camera != nullptr)
		{
			wi::renderer::BindCameraCB(
				*stereo_culling_camera,
				*stereo_culling_camera,
				camera_reflection,
				cmd
			);
		}
		else
		{
			BindCameraCB_Eye(cmd);
		}
	}
	void RenderPath3D::BindCameraCB_Geometry(CommandList cmd) const
	{
		if (IsStereoPrimary())
		{
			wi::renderer::BindCameraCB_Stereo(
				*camera,
				camera_previous,
				camera_reflection,
				*stereo_secondary->camera,
				stereo_secondary->camera_previous,
				stereo_secondary->camera_reflection,
				cmd
			);
		}
		else
		{
			BindCameraCB_Eye(cmd);
		}
	}

	void RenderPath3D::BindCameraCB_Reflection(CommandList cmd) const
	{
		if (IsStereoPrimary())
		{
			wi::renderer::BindCameraCB_Stereo(
				camera_reflection,
				camera_reflection_previous,
				camera_reflection,
				stereo_secondary->camera_reflection,
				stereo_secondary->camera_reflection_previous,
				stereo_secondary->camera_reflection,
				cmd
			);
		}
		else
		{
			wi::renderer::BindCameraCB(camera_reflection, camera_reflection_previous, camera_reflection, cmd);
		}
	}

	void RenderPath3D::ResizeBuffers()
	{
		first_frame = true;
		DeleteGPUResources();

		GraphicsDevice* device = wi::graphics::GetDevice();

		// In stereo mode, the textures that the geometry is rendered into are array slices of the primary's texture arrays:
		const bool stereo = IsStereoPrimary() || IsStereoSecondary();
		RenderPath3D* stereo_owner = IsStereoSecondary() ? stereo_primary : this;
		if (IsStereoPrimary())
		{
			stereo_generation++;
		}
		else if (IsStereoSecondary())
		{
			stereo_generation = stereo_primary->stereo_generation;
		}
		auto create_stereo_slice = [&](TextureDesc desc, Texture RenderPath3D::* array_member, Texture& eye_texture, const char* name) {
			if (stereo_owner == this)
			{
				desc.array_size = 2;
				device->CreateTexture(&desc, nullptr, &(this->*array_member));
				device->SetName(&(this->*array_member), name);
			}
			bool success = device->CreateTextureSlice(&(stereo_owner->*array_member), stereo_owner == this ? 0 : 1, &eye_texture);
			assert(success);
		};

		XMUINT2 internalResolution = GetInternalResolution();
		camera->width = (float)internalResolution.x;
		camera->height = (float)internalResolution.y;

		// Render targets:
		GraphicsDevice::AliasingAllocator aliasing_allocator = device->CreateAliasingAllocator();

		// Aliased texture descriptions:
		TextureDesc desc_rtPostprocess;
		{
			desc_rtPostprocess.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc_rtPostprocess.format = wi::renderer::format_rendertarget_main;
			desc_rtPostprocess.width = internalResolution.x;
			desc_rtPostprocess.height = internalResolution.y;
		}
		TextureDesc desc_rtPrimitiveID;
		{
			desc_rtPrimitiveID.format = wi::renderer::format_idbuffer;
			desc_rtPrimitiveID.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			if (getMSAASampleCount() > 1)
			{
				desc_rtPrimitiveID.bind_flags |= BindFlag::UNORDERED_ACCESS;
			}
			desc_rtPrimitiveID.width = internalResolution.x;
			desc_rtPrimitiveID.height = internalResolution.y;
			desc_rtPrimitiveID.sample_count = 1;
			desc_rtPrimitiveID.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
		}
		TextureDesc desc_rtSceneCopy;
		{
			desc_rtSceneCopy.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS | BindFlag::RENDER_TARGET;
			desc_rtSceneCopy.format = wi::renderer::format_rendertarget_main;
			desc_rtSceneCopy.width = internalResolution.x / 4;
			desc_rtSceneCopy.height = internalResolution.y / 4;
			desc_rtSceneCopy.mip_levels = std::min(8u, (uint32_t)std::log2(std::max(desc_rtSceneCopy.width, desc_rtSceneCopy.height)));
		}
		TextureDesc desc_rtParticleDistortion;
		{
			desc_rtParticleDistortion.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			desc_rtParticleDistortion.format = Format::R16G16_FLOAT;
			desc_rtParticleDistortion.width = internalResolution.x;
			desc_rtParticleDistortion.height = internalResolution.y;
			desc_rtParticleDistortion.sample_count = 1;
		}
		TextureDesc desc_rtWaterRipple;
		{
			desc_rtWaterRipple.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			desc_rtWaterRipple.format = Format::R16G16_FLOAT;
			desc_rtWaterRipple.width = internalResolution.x / 8;
			desc_rtWaterRipple.height = internalResolution.y / 8;
			desc_rtWaterRipple.sample_count = 1;
		}
		TextureDesc desc_rtAO;
		{
			desc_rtAO.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS | BindFlag::RENDER_TARGET;
			desc_rtAO.format = Format::R8_UNORM;
			desc_rtAO.width = internalResolution.x; // max ao res
			desc_rtAO.height = internalResolution.y; // max ao res
		}

		// Main allocation for aliasing:
		offset_rtPostprocess = offset_rtPrimitiveID = offset_rtSceneCopy = aliasing_allocator.Add({ &desc_rtPostprocess, &desc_rtPrimitiveID, &desc_rtSceneCopy });
		offset_rtParticleDistortion = offset_rtWaterRipple = offset_rtAO = aliasing_allocator.Add({ &desc_rtParticleDistortion, &desc_rtWaterRipple, &desc_rtAO });
		aliasingAllocation = aliasing_allocator.Commit();
		device->SetName(&aliasingAllocation, "renderpath3D.aliasingAllocation");

		// Aliasing placements:
		{
			device->CreateTexture(&desc_rtPostprocess, nullptr, &rtPostprocess, &aliasingAllocation, offset_rtPostprocess); // Aliased!
			device->SetName(&rtPostprocess, "renderpath3D.rtPostprocess");
		}
		{
			TextureDesc desc = desc_rtPrimitiveID;
			if (!stereo || getMSAASampleCount() > 1)
			{
				device->CreateTexture(&desc, nullptr, &rtPrimitiveID, &aliasingAllocation, offset_rtPrimitiveID); // Aliased!
				device->SetName(&rtPrimitiveID, "renderpath3D.rtPrimitiveID");
			}
			if (getMSAASampleCount() > 1)
			{
				desc.sample_count = getMSAASampleCount();
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
				desc.misc_flags = ResourceMiscFlag::NONE;
				if (stereo)
				{
					create_stereo_slice(desc, &RenderPath3D::stereo_rtPrimitiveID_render, rtPrimitiveID_render, "renderpath3D.stereo_rtPrimitiveID_render");
				}
				else
				{
					device->CreateTexture(&desc, nullptr, &rtPrimitiveID_render);
					device->SetName(&rtPrimitiveID_render, "renderpath3D.rtPrimitiveID_render");
				}
			}
			else
			{
				if (stereo)
				{
					create_stereo_slice(desc, &RenderPath3D::stereo_rtPrimitiveID_render, rtPrimitiveID, "renderpath3D.stereo_rtPrimitiveID_render");
				}
				rtPrimitiveID_render = rtPrimitiveID;
			}
		}
		{
			device->CreateTextureZeroed(&desc_rtSceneCopy, &rtSceneCopy);
			device->SetName(&rtSceneCopy, "renderpath3D.rtSceneCopy");

			device->CreateTexture(&desc_rtSceneCopy, nullptr, &rtSceneCopy_tmp, &aliasingAllocation, offset_rtSceneCopy); // Aliased!
			device->SetName(&rtSceneCopy_tmp, "renderpath3D.rtSceneCopy_tmp");

			device->CreateMipgenSubresources(rtSceneCopy);
			device->CreateMipgenSubresources(rtSceneCopy_tmp);
		}
		{
			TextureDesc desc = desc_rtParticleDistortion;
			device->CreateTexture(&desc, nullptr, &rtParticleDistortion, &aliasingAllocation, offset_rtParticleDistortion); // Aliased!
			device->SetName(&rtParticleDistortion, "renderpath3D.rtParticleDistortion");
			if (getMSAASampleCount() > 1)
			{
				desc.sample_count = getMSAASampleCount();
				desc.misc_flags = ResourceMiscFlag::NONE;
				device->CreateTexture(&desc, nullptr, &rtParticleDistortion_render);
				device->SetName(&rtParticleDistortion_render, "renderpath3D.rtParticleDistortion_render");
			}
			else
			{
				rtParticleDistortion_render = rtParticleDistortion;
			}
		}

		// Regular texture creations:
		{
			TextureDesc desc;
			desc.format = wi::renderer::format_rendertarget_main;
			desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.sample_count = 1;
			if (stereo && getMSAASampleCount() <= 1)
			{
				create_stereo_slice(desc, &RenderPath3D::stereo_rtMain_render, rtMain, "renderpath3D.stereo_rtMain_render");
			}
			else
			{
				device->CreateTexture(&desc, nullptr, &rtMain);
				device->SetName(&rtMain, "renderpath3D.rtMain");
			}

			if (getMSAASampleCount() > 1)
			{
				desc.sample_count = getMSAASampleCount();
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;

				if (stereo)
				{
					create_stereo_slice(desc, &RenderPath3D::stereo_rtMain_render, rtMain_render, "renderpath3D.stereo_rtMain_render");
				}
				else
				{
					device->CreateTexture(&desc, nullptr, &rtMain_render);
					device->SetName(&rtMain_render, "renderpath3D.rtMain_render");
				}
				
				// Note: graphics API can downgrade sample count for last supported value, this will be reflected in the renderpath setting too
				msaaSampleCount = std::min(msaaSampleCount, rtMain_render.desc.sample_count);
			}
			else
			{
				rtMain_render = rtMain;
			}
		}
		{
			TextureDesc desc;
			desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R10G10B10A2_UNORM;
			desc.width = internalResolution.x / 4;
			desc.height = internalResolution.y / 4;
			desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADER_RESOURCE;
			device->CreateTexture(&desc, nullptr, &rtGUIBlurredBackground[0]);
			device->SetName(&rtGUIBlurredBackground[0], "renderpath3D.rtGUIBlurredBackground[0]");

			desc.width /= 4;
			desc.height /= 4;
			device->CreateTexture(&desc, nullptr, &rtGUIBlurredBackground[1]);
			device->SetName(&rtGUIBlurredBackground[1], "renderpath3D.rtGUIBlurredBackground[1]");
			device->CreateTexture(&desc, nullptr, &rtGUIBlurredBackground[2]);
			device->SetName(&rtGUIBlurredBackground[2], "renderpath3D.rtGUIBlurredBackground[2]");
		}
		if (device->CheckCapability(GraphicsDeviceCapability::VARIABLE_RATE_SHADING_TIER2) &&
			wi::renderer::GetVariableRateShadingClassification())
		{
			uint32_t tileSize = device->GetVariableRateShadingTileSize();

			TextureDesc desc;
			desc.layout = ResourceState::UNORDERED_ACCESS;
			desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADING_RATE;
			desc.format = Format::R8_UINT;
			desc.width = (internalResolution.x + tileSize - 1) / tileSize;
			desc.height = (internalResolution.y + tileSize - 1) / tileSize;

			device->CreateTexture(&desc, nullptr, &rtShadingRate);
			device->SetName(&rtShadingRate, "renderpath3D.rtShadingRate");
		}

		// Depth buffers:
		{
			TextureDesc desc;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;

			desc.sample_count = getMSAASampleCount();
			desc.layout = ResourceState::DEPTHSTENCIL;
			desc.format = wi::renderer::format_depthbuffer_main;
			desc.bind_flags = BindFlag::DEPTH_STENCIL | BindFlag::SHADER_RESOURCE; // (ResolveDepthMips)
			if (stereo)
			{
				create_stereo_slice(desc, &RenderPath3D::stereo_depthBuffer_Main, depthBuffer_Main, "renderpath3D.stereo_depthBuffer_Main");
			}
			else
			{
				device->CreateTexture(&desc, nullptr, &depthBuffer_Main);
				device->SetName(&depthBuffer_Main, "renderpath3D.depthBuffer_Main");
			}

			desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
			desc.format = Format::R32_FLOAT;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.sample_count = 1;
			desc.mip_levels = 5;
			device->CreateTexture(&desc, nullptr, &depthBuffer_Copy);
			device->SetName(&depthBuffer_Copy, "renderpath3D.depthBuffer_Copy");
			device->CreateTexture(&desc, nullptr, &depthBuffer_Copy1);
			device->SetName(&depthBuffer_Copy1, "renderpath3D.depthBuffer_Copy1");

			device->CreateMipgenSubresources(depthBuffer_Copy);
			device->CreateMipgenSubresources(depthBuffer_Copy1);
		}

		// Other resources:
		{
			TextureDesc desc;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.mip_levels = 1;
			desc.array_size = 1;
			desc.format = Format::R8G8B8A8_UNORM;
			desc.sample_count = 1;
			desc.usage = Usage::DEFAULT;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.layout = ResourceState::SHADER_RESOURCE;

			device->CreateTexture(&desc, nullptr, &debugUAV);
			device->SetName(&debugUAV, "renderpath3D.debugUAV");
		}
		wi::renderer::CreateTiledLightResources(tiledLightResources, internalResolution);
		wi::renderer::CreateScreenSpaceShadowResources(screenspaceshadowResources, internalResolution);

		// These can trigger resource creations if needed:
		setAO(ao);
		setSSREnabled(ssrEnabled);
		setSSGIEnabled(ssgiEnabled);
		setRaytracedReflectionsEnabled(raytracedReflectionsEnabled);
		setRaytracedDiffuseEnabled(raytracedDiffuseEnabled);
		setFSREnabled(fsrEnabled);
		setFSR2Enabled(fsr2Enabled);
		setEyeAdaptionEnabled(eyeAdaptionEnabled);
		setReflectionsEnabled(reflectionsEnabled);
		setBloomEnabled(bloomEnabled);
		setVolumeLightsEnabled(volumeLightsEnabled);
		setLightShaftsEnabled(lightShaftsEnabled);
		setOutlineEnabled(outlineEnabled);

		RenderPath2D::ResizeBuffers();
	}

	void RenderPath3D::PreUpdate()
	{
		camera_previous = *camera;
		camera_reflection_previous = camera_reflection;
	}

	void RenderPath3D::ShiftOrigin(const XMFLOAT3& by)
	{
		camera_previous.ShiftOrigin(by);
		camera_reflection.ShiftOrigin(by);
		camera_reflection_previous.ShiftOrigin(by);
	}

	void RenderPath3D::Update(float dt)
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		RenderPath2D::Update(dt);

		wi::renderer::SetShadowsEnabled(getShadowsEnabled());

		const bool hw_raytrace = device->CheckCapability(GraphicsDeviceCapability::RAYTRACING);
		if (getSceneUpdateEnabled())
		{
			if (wi::renderer::GetSurfelGIEnabled() ||
				wi::renderer::GetDDGIEnabled() ||
				(hw_raytrace && wi::renderer::GetRaytracedShadowsEnabled()) ||
				(hw_raytrace && getAO() == AO_RTAO) ||
				(hw_raytrace && getRaytracedReflectionEnabled()) ||
				(hw_raytrace && getRaytracedDiffuseEnabled())
				)
			{
				scene->SetAccelerationStructureUpdateRequested(true);
			}
			scene->camera = *camera;
			scene->Update(dt * wi::renderer::GetGameSpeed());
		}
	}

	void RenderPath3D::PreRender()
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		if (rtMain_render.desc.sample_count != msaaSampleCount)
		{
			ResizeBuffers();
		}

		if (IsStereoSecondary())
		{
			if (stereo_generation != stereo_primary->stereo_generation)
			{
				// The primary recreated the texture arrays, so the slices must be recreated too:
				ResizeBuffers();
			}
			// Culling was already done by the primary for both eyes:
			CopyVisibility(visibility_main, stereo_primary->visibility_main);
		}
		else
		{
			// Frustum culling for main camera:
			visibility_main.layerMask = getLayerMask();
			visibility_main.scene = scene;
			visibility_main.camera = IsStereoPrimary() && stereo_culling_camera != nullptr ? stereo_culling_camera : camera;
			visibility_main.flags = wi::renderer::Visibility::ALLOW_EVERYTHING;
			if (!IsOcclusionCullingActive())
			{
				visibility_main.flags &= ~wi::renderer::Visibility::ALLOW_OCCLUSION_CULLING;
			}
			wi::renderer::UpdateVisibility(visibility_main);

			if (planar_reflection_occlusion && !scene->weather.IsOceanEnabled())
			{
				uint64_t samples = 0;
				ForEachStereoEye([&](const RenderPath3D& eye) { samples += const_cast<RenderPath3D&>(eye).ReadReflectorSamples(); });
				// A few pixels between the grass are not worth it (0.01 to 0.02% of the image, that is about 30 x 30 pixels):
				const uint64_t total = uint64_t(depthBuffer_Main.desc.width) * depthBuffer_Main.desc.height * depthBuffer_Main.desc.sample_count;
				reflector_visible = samples > total / (reflector_visible ? 10000 : 5000);
				visibility_main.planar_reflection_visible &= reflector_visible;
			}
		}

		if (visibility_main.planar_reflection_visible)
		{
			const auto reflect = [&](CameraComponent& mirrored, const CameraComponent& source) {
				mirrored = source;
				mirrored.jitter = XMFLOAT2(0, 0);
				if (mirrored.IsCustomProjectionEnabled())
				{
					// The mirrored camera sees left and right swapped, so the asymmetric projection of the eye of a headset is
					//	turned around too. Otherwise its image doesn't contain the edge of the eye:
					mirrored.Projection._31 *= -1;
				}
				mirrored.Reflect(visibility_main.reflectionPlane);
			};
			reflect(camera_reflection, *camera);
			const bool stereo_culling = IsStereoPrimary() && stereo_culling_camera != nullptr;
			if (stereo_culling)
			{
				reflect(stereo_culling_camera_reflection, *stereo_culling_camera);
			}
			// Frustum culling for planar reflections (the primary does it for both eyes):
			if (getReflectionsEnabled() && !IsStereoSecondary())
			{
				visibility_reflection.layerMask = getLayerMask();
				visibility_reflection.scene = scene;
				visibility_reflection.camera = stereo_culling ? &stereo_culling_camera_reflection : &camera_reflection;
				visibility_reflection.flags =
					wi::renderer::Visibility::ALLOW_OBJECTS |
					wi::renderer::Visibility::ALLOW_EMITTERS |
					wi::renderer::Visibility::ALLOW_HAIRS |
					wi::renderer::Visibility::ALLOW_LIGHTS
					;
				wi::renderer::UpdateVisibility(visibility_reflection);
			}
		}

		XMUINT2 internalResolution = GetInternalResolution();

		if (!IsStereoSecondary())
		{
			UpdateFoveation(); // for both eyes
		}

		if (IsStereoSecondary())
		{
			// The frame data is shared between the eyes:
			frameCB = stereo_primary->frameCB;
		}
		else
		{
			wi::renderer::UpdatePerFrameData(
				*scene,
				visibility_main,
				frameCB,
				getSceneUpdateEnabled() ? scene->dt : 0
			);
		}

		if (getFSR2Enabled())
		{
			camera->jitter = fsr2Resources.GetJitter();
		}
		else if (wi::renderer::GetTemporalAAEnabled() && wi::renderer::GetWireframeMode() == wi::renderer::WIREFRAME_DISABLED)
		{
			const XMFLOAT4& halton = wi::math::GetHaltonSequence(wi::graphics::GetDevice()->GetFrameCount() % 256);
			camera->jitter.x = (halton.x * 2 - 1) / (float)internalResolution.x;
			camera->jitter.y = (halton.y * 2 - 1) / (float)internalResolution.y;
			if (!temporalAAResources.IsValid())
			{
				wi::renderer::CreateTemporalAAResources(temporalAAResources, internalResolution);
			}
		}
		else
		{
			camera->jitter = XMFLOAT2(0, 0);
			temporalAAResources = {};
		}

		camera_reflection.jitter = XMFLOAT2(0, 0);

		camera->UpdateCamera();
		if (visibility_main.planar_reflection_visible)
		{
			camera_reflection.UpdateCamera();
		}

		if (getAO() != AO_RTAO)
		{
			rtaoResources.frame = 0;
		}
		if (!wi::renderer::GetRaytracedShadowsEnabled())
		{
			rtshadowResources.frame = 0;
		}
		if (!getSSREnabled() && !getRaytracedReflectionEnabled())
		{
			rtSSR = {};
		}
		if (!getSSGIEnabled())
		{
			rtSSGI = {};
		}
		if (!getRaytracedDiffuseEnabled())
		{
			rtRaytracedDiffuse = {};
		}
		if (getAO() == AO_DISABLED)
		{
			rtAO = {};
		}

		if (wi::renderer::GetRaytracedShadowsEnabled() && device->CheckCapability(GraphicsDeviceCapability::RAYTRACING))
		{
			if (!rtshadowResources.denoised.IsValid())
			{
				wi::renderer::CreateRTShadowResources(rtshadowResources, internalResolution);
			}
		}
		else
		{
			rtshadowResources = {};
		}

		if (scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective())
		{
			if (!aerialperspectiveResources.texture_output.IsValid())
			{
				wi::renderer::CreateAerialPerspectiveResources(aerialperspectiveResources, internalResolution);
			}
			if (getReflectionsEnabled() && depthBuffer_Reflection.IsValid())
			{
				if (!aerialperspectiveResources_reflection.texture_output.IsValid())
				{
					wi::renderer::CreateAerialPerspectiveResources(aerialperspectiveResources_reflection, XMUINT2(depthBuffer_Reflection.desc.width, depthBuffer_Reflection.desc.height));
				}
			}
			else
			{
				aerialperspectiveResources_reflection = {};
			}
		}
		else
		{
			aerialperspectiveResources = {};
		}

		if (scene->weather.IsVolumetricClouds())
		{
			if (!volumetriccloudResources.texture_cloudRender.IsValid())
			{
				wi::renderer::CreateVolumetricCloudResources(volumetriccloudResources, internalResolution);
			}
			volumetriccloudResources.AdvanceFrame();
		}
		else
		{
			volumetriccloudResources = {};
		}

		if (!scene->waterRipples.empty() && rtParticleDistortion.IsValid())
		{
			if (!rtWaterRipple.IsValid())
			{
				TextureDesc desc;
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
				desc.format = Format::R16G16_FLOAT;
				desc.width = internalResolution.x / 8;
				desc.height = internalResolution.y / 8;
				device->CreateTexture(&desc, nullptr, &rtWaterRipple, &aliasingAllocation, offset_rtWaterRipple); // aliased!
				device->SetName(&rtWaterRipple, "renderpath3D.rtWaterRipple");
			}
		}
		else
		{
			rtWaterRipple = {};
		}
		if (wi::renderer::GetSurfelGIEnabled())
		{
			if (!surfelGIResources.result.IsValid())
			{
				wi::renderer::CreateSurfelGIResources(surfelGIResources, internalResolution);
			}
		}

		if (wi::renderer::GetVXGIEnabled())
		{
			if (!vxgiResources.IsValid())
			{
				wi::renderer::CreateVXGIResources(vxgiResources, internalResolution);
			}
		}
		else
		{
			vxgiResources = {};
		}

		// Check whether reprojected depth is required:
		if (!first_frame && wi::renderer::IsMeshShaderAllowed() && wi::renderer::IsMeshletOcclusionCullingEnabled())
		{
			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R16_UNORM;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.mip_levels = GetMipCount(desc.width, desc.height, 1, 4);
			desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
			device->CreateTexture(&desc, nullptr, &reprojectedDepth);
			device->SetName(&reprojectedDepth, "renderpath3D.reprojectedDepth");

			for (uint32_t i = 0; i < reprojectedDepth.desc.mip_levels; ++i)
			{
				int subresource_index;
				subresource_index = device->CreateSubresource(&reprojectedDepth, SubresourceType::SRV, 0, 1, i, 1);
				assert(subresource_index == i);
				subresource_index = device->CreateSubresource(&reprojectedDepth, SubresourceType::UAV, 0, 1, i, 1);
				assert(subresource_index == i);
			}
		}
		else
		{
			reprojectedDepth = {};
		}

		// Check whether velocity buffer is required:
		if (
			getMotionBlurEnabled() ||
			wi::renderer::GetTemporalAAEnabled() ||
			getSSREnabled() ||
			getSSGIEnabled() ||
			getRaytracedReflectionEnabled() ||
			getRaytracedDiffuseEnabled() ||
			wi::renderer::GetRaytracedShadowsEnabled() ||
			getAO() == AO::AO_RTAO ||
			wi::renderer::GetVariableRateShadingClassification() ||
			getFSR2Enabled() ||
			reprojectedDepth.IsValid()
			)
		{
			if (!rtVelocity.IsValid())
			{
				TextureDesc desc;
				desc.format = Format::R16G16_FLOAT;
				desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS | BindFlag::RENDER_TARGET;
				desc.width = internalResolution.x;
				desc.height = internalResolution.y;
				desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
				device->CreateTexture(&desc, nullptr, &rtVelocity);
				device->SetName(&rtVelocity, "renderpath3D.rtVelocity");
			}
		}
		else
		{
			rtVelocity = {};
		}

		// Check whether shadow mask is required:
		if (wi::renderer::GetScreenSpaceShadowsEnabled() || wi::renderer::GetRaytracedShadowsEnabled())
		{
			if (!rtShadow.IsValid())
			{
				TextureDesc desc;
				desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
				desc.format = Format::R8_UNORM;
				desc.array_size = 16;
				desc.width = internalResolution.x;
				desc.height = internalResolution.y;
				desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
				device->CreateTexture(&desc, nullptr, &rtShadow);
				device->SetName(&rtShadow, "renderpath3D.rtShadow");
			}
		}
		else
		{
			rtShadow = {};
		}

		if (getFSR2Enabled())
		{
			// FSR2 also acts as a temporal AA, so we inform the shaders about it here
			//	This will allow improved stochastic alpha test transparency
			frameCB.options |= OPTION_BIT_TEMPORALAA_ENABLED;
			uint x = frameCB.frame_count % 4;
			uint y = frameCB.frame_count / 4;
			frameCB.temporalaa_samplerotation = (x & 0x000000FF) | ((y & 0x000000FF) << 8);
		}

		// Check whether visibility resources are required:
		if (
			visibility_shading_in_compute ||
			getSSREnabled() ||
			getSSGIEnabled() ||
			getRaytracedReflectionEnabled() ||
			getRaytracedDiffuseEnabled() ||
			wi::renderer::GetScreenSpaceShadowsEnabled() ||
			wi::renderer::GetRaytracedShadowsEnabled() ||
			wi::renderer::GetVXGIEnabled()
			)
		{
			if (!visibilityResources.IsValid())
			{
				wi::renderer::CreateVisibilityResources(visibilityResources, internalResolution);
			}
		}
		else
		{
			visibilityResources.DeleteOptionalResources();
			if (!visibilityResources.IsValidSimple())
			{
				wi::renderer::CreateVisibilityResourcesSimple(visibilityResources, internalResolution);
			}
		}

		// Check for depth of field allocation:
		if (getDepthOfFieldEnabled() &&
			getDepthOfFieldStrength() > 0 &&
			camera->aperture_size > 0
			)
		{
			if (!depthoffieldResources.IsValid())
			{
				XMUINT2 resolution = GetInternalResolution();
				if (getFSR2Enabled())
				{
					resolution = XMUINT2(GetPhysicalWidth(), GetPhysicalHeight());
				}
				wi::renderer::CreateDepthOfFieldResources(depthoffieldResources, resolution);
			}
		}
		else
		{
			depthoffieldResources = {};
		}

		// Check for motion blur allocation:
		if (getMotionBlurEnabled() && getMotionBlurStrength() > 0)
		{
			if (!motionblurResources.IsValid())
			{
				XMUINT2 resolution = GetInternalResolution();
				if (getFSR2Enabled())
				{
					resolution = XMUINT2(GetPhysicalWidth(), GetPhysicalHeight());
				}
				wi::renderer::CreateMotionBlurResources(motionblurResources, resolution);
			}
		}
		else
		{
			motionblurResources = {};
		}

		// Keep a copy of last frame's depth buffer for temporal disocclusion checks, so swap with current one every frame:
		std::swap(depthBuffer_Copy, depthBuffer_Copy1);

		primitiveID_required = IsPrimitiveIDRequired();

		visibilityResources.depthbuffer = &depthBuffer_Copy;
		if (getMSAASampleCount() > 1)
		{
			visibilityResources.primitiveID_resolved = &rtPrimitiveID;
		}
		else
		{
			visibilityResources.primitiveID_resolved = nullptr;
		}

		camera->canvas.init(*this);
		camera->width = (float)internalResolution.x;
		camera->height = (float)internalResolution.y;
		camera->scissor = GetScissorInternalResolution();
		camera->sample_count = depthBuffer_Main.desc.sample_count;
		camera->shadercamera_options = SHADERCAMERA_OPTION_NONE;
		camera->texture_primitiveID_index = primitiveID_required ? device->GetDescriptorIndex(&rtPrimitiveID, SubresourceType::SRV) : -1;
		camera->texture_depth_index = device->GetDescriptorIndex(&depthBuffer_Copy, SubresourceType::SRV);
		camera->texture_velocity_index = device->GetDescriptorIndex(&rtVelocity, SubresourceType::SRV);
		camera->texture_normal_roughness_index = device->GetDescriptorIndex(&visibilityResources.texture_normal_roughness, SubresourceType::SRV);
		camera->buffer_entitytiles_index = device->GetDescriptorIndex(&tiledLightResources.entityTiles, SubresourceType::SRV);
		// (without a reflection in this frame the texture holds an old one)
		camera->texture_reflection_index = IsPlanarReflectionActive() ? device->GetDescriptorIndex(&rtReflection, SubresourceType::SRV) : -1;
		camera->texture_reflection_depth_index = IsPlanarReflectionActive() ? device->GetDescriptorIndex(&depthBuffer_Reflection, SubresourceType::SRV) : -1;
		camera->texture_refraction_index = device->GetDescriptorIndex(&rtSceneCopy, SubresourceType::SRV);
		camera->texture_waterriples_index = device->GetDescriptorIndex(&rtWaterRipple, SubresourceType::SRV);
		camera->texture_ao_index = device->GetDescriptorIndex(&rtAO, SubresourceType::SRV);
		camera->texture_ssr_index = device->GetDescriptorIndex(&rtSSR, SubresourceType::SRV);
		camera->texture_ssgi_index = device->GetDescriptorIndex(&rtSSGI, SubresourceType::SRV);
		if (rtShadow.IsValid())
		{
			camera->shadercamera_options |= SHADERCAMERA_OPTION_USE_SHADOW_MASK;
			camera->texture_rtshadow_index = device->GetDescriptorIndex(&rtShadow, SubresourceType::SRV);
		}
		else
		{
			camera->texture_rtshadow_index = device->GetDescriptorIndex(wi::texturehelper::getWhite(), SubresourceType::SRV); // AMD descriptor branching fix
		}
		camera->texture_rtdiffuse_index = device->GetDescriptorIndex(&rtRaytracedDiffuse, SubresourceType::SRV);
		camera->texture_surfelgi_index = device->GetDescriptorIndex(&surfelGIResources.result, SubresourceType::SRV);
		camera->texture_vxgi_diffuse_index = device->GetDescriptorIndex(&vxgiResources.diffuse, SubresourceType::SRV);
		if (wi::renderer::GetVXGIReflectionsEnabled())
		{
			camera->texture_vxgi_specular_index = device->GetDescriptorIndex(&vxgiResources.specular, SubresourceType::SRV);
		}
		else
		{
			camera->texture_vxgi_specular_index = -1;
		}
		camera->texture_reprojected_depth_index = device->GetDescriptorIndex(&reprojectedDepth, SubresourceType::SRV);

		camera_reflection.canvas.init(*this);
		camera_reflection.width = (float)depthBuffer_Reflection_render.desc.width;
		camera_reflection.height = (float)depthBuffer_Reflection_render.desc.height;
		camera_reflection.scissor.left = 0;
		camera_reflection.scissor.top = 0;
		camera_reflection.scissor.right = (int)depthBuffer_Reflection_render.desc.width;
		camera_reflection.scissor.bottom = (int)depthBuffer_Reflection_render.desc.height;
		camera_reflection.sample_count = depthBuffer_Reflection_render.desc.sample_count;
		camera_reflection.shadercamera_options = SHADERCAMERA_OPTION_NONE;
		camera_reflection.texture_primitiveID_index = -1;
		camera_reflection.texture_depth_index = device->GetDescriptorIndex(&depthBuffer_Reflection, SubresourceType::SRV);
		camera_reflection.texture_velocity_index = -1;
		camera_reflection.texture_normal_roughness_index = -1;
		camera_reflection.buffer_entitytiles_index = device->GetDescriptorIndex(&tiledLightResources_planarReflection.entityTiles, SubresourceType::SRV);
		camera_reflection.texture_reflection_index = -1;
		camera_reflection.texture_reflection_depth_index = -1;
		camera_reflection.texture_refraction_index = -1;
		camera_reflection.texture_waterriples_index = -1;
		camera_reflection.texture_ao_index = -1;
		camera_reflection.texture_ssr_index = -1;
		camera_reflection.texture_ssgi_index = -1;
		camera_reflection.texture_rtshadow_index = device->GetDescriptorIndex(wi::texturehelper::getWhite(), SubresourceType::SRV); // AMD descriptor branching fix
		camera_reflection.texture_rtdiffuse_index = -1;
		camera_reflection.texture_surfelgi_index = -1;
		camera_reflection.texture_vxgi_diffuse_index = -1;
		camera_reflection.texture_vxgi_specular_index = -1;
		camera_reflection.texture_reprojected_depth_index = -1;

		video_cmd = {};
		if (getSceneUpdateEnabled() && scene->videos.GetCount() > 0)
		{
			for (size_t i = 0; i < scene->videos.GetCount(); ++i)
			{
				const wi::scene::VideoComponent& video = scene->videos[i];
				if (wi::video::IsDecodingRequired(&video.videoinstance))
				{
					video_cmd = device->BeginCommandList(QUEUE_VIDEO_DECODE);
					break;
				}
			}
			for (size_t i = 0; i < scene->videos.GetCount(); ++i)
			{
				wi::scene::VideoComponent& video = scene->videos[i];
				wi::video::DecodeVideo(&video.videoinstance, video_cmd);
			}
		}

		if (getMeshBlendEnabled() && visibility_main.IsMeshBlendVisible())
		{
			if (!meshblendResources.IsValid())
			{
				wi::renderer::CreateMeshBlendResources(meshblendResources, internalResolution);
			}
		}
		else
		{
			meshblendResources = {};
		}

		prerender_happened = true;

		ocean_visible = scene->weather.IsOceanEnabled() && scene->ocean.IsValid() && (!scene->ocean.IsOccluded() || !wi::renderer::GetOcclusionCullingEnabled());
		ocean_behind_clouds = ocean_visible && scene->weather.IsVolumetricClouds() && camera->Eye.y > scene->weather.volumetricCloudParameters.cloudStartHeight;

		RenderPath2D::PreRender();
	}

	void RenderPath3D::Render() const
	{
		if (!prerender_happened)
		{
			// Since 0.71.694: PreRender must be called before Render() because it sets up rendering resources!
			//	The proper fix is to call PreRender() yourself for a manually managed RenderPath3D
			//	But if you don't do that, as a last resort it will be called here using const_cast
			assert(0);
			const_cast<RenderPath3D*>(this)->PreRender();
		}
		prerender_happened = false;

		if (IsStereoSecondary())
		{
			// The primary render path renders for this one too
			return;
		}

		GraphicsDevice* device = wi::graphics::GetDevice();
		wi::jobsystem::context ctx;

		CommandList cmd_copypages;
		if (scene->terrains.GetCount() > 0)
		{
			cmd_copypages = device->BeginCommandList(QUEUE_COPY);
			wi::jobsystem::Execute(ctx, [this, cmd_copypages](wi::jobsystem::JobArgs args) {
				for (size_t i = 0; i < scene->terrains.GetCount(); ++i)
				{
					scene->terrains[i].CopyVirtualTexturePageStatusGPU(cmd_copypages);
				}
			});
		}

		// Preparing the frame:
		CommandList cmd = device->BeginCommandList();
		wi::renderer::ProcessDeferredTextureRequests(cmd); // Execute it first thing in the frame here, on main thread, to not allow other thread steal it and execute on different command list!
		CommandList cmd_prepareframe = cmd;
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			GraphicsDevice* device = wi::graphics::GetDevice();

			BindCameraCB_Shared(cmd);
			wi::renderer::UpdateRenderData(visibility_main, frameCB, cmd);

			ForEachStereoEye([&](const RenderPath3D& eye) {
				GPUBarrier barriers[] = {
					GPUBarrier::Image(&eye.debugUAV, eye.debugUAV.desc.layout, ResourceState::UNORDERED_ACCESS),
					GPUBarrier::Aliasing(&eye.rtPostprocess, &eye.rtPrimitiveID),
				};
				device->Barrier(barriers, arraysize(barriers), cmd);
			});

		});

		// async compute parallel with depth prepass
		cmd = device->BeginCommandList(QUEUE_COMPUTE);
		CommandList cmd_prepareframe_async = cmd;
		device->WaitCommandList(cmd, cmd_prepareframe);
		if (cmd_copypages.IsValid())
		{
			device->WaitCommandList(cmd, cmd_copypages);
		}
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {

			BindCameraCB_Shared(cmd);
			wi::renderer::UpdateRenderDataAsync(visibility_main, frameCB, cmd);

			if (scene->IsWetmapProcessingRequired())
			{
				wi::renderer::RefreshWetmaps(visibility_main, cmd);
			}

			if (scene->IsAccelerationStructureUpdateRequested())
			{
				wi::renderer::UpdateRaytracingAccelerationStructures(*scene, cmd);
			}

			if (wi::renderer::GetSurfelGIEnabled())
			{
				wi::renderer::SurfelGI(
					surfelGIResources,
					*scene,
					cmd
				);
			}

			if (wi::renderer::GetDDGIEnabled() && getSceneUpdateEnabled())
			{
				wi::renderer::DDGI(
					*scene,
					cmd
				);
			}

		});

		static const uint32_t drawscene_flags =
			wi::renderer::DRAWSCENE_OPAQUE |
			wi::renderer::DRAWSCENE_IMPOSTOR |
			wi::renderer::DRAWSCENE_HAIRPARTICLE |
			wi::renderer::DRAWSCENE_TESSELLATION |
			wi::renderer::DRAWSCENE_MAINCAMERA
			;

		// Main camera depth prepass:
		cmd = device->BeginCommandList();
		CommandList cmd_maincamera_prepass = cmd;
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {

			GraphicsDevice* device = wi::graphics::GetDevice();

			const bool stereo = IsStereoPrimary();
			BindCameraCB_Shared(cmd);

			wi::renderer::RefreshImpostors(*scene, cmd);

			ForEachStereoEye([&](const RenderPath3D& eye) {
				if (eye.reprojectedDepth.IsValid())
				{
					eye.BindCameraCB_Eye(cmd);
					wi::renderer::ComputeReprojectedDepthPyramid(
						eye.depthBuffer_Copy,
						eye.rtVelocity,
						eye.reprojectedDepth,
						cmd
					);
				}
			});

			// Geometry is rendered for both eyes at once in stereo mode:
			BindCameraCB_Geometry(cmd);

			const Texture& depth_target = stereo ? stereo_depthBuffer_Main : depthBuffer_Main;
			const RENDERPASS prepass = primitiveID_required ? RENDERPASS_PREPASS : RENDERPASS_PREPASS_DEPTHONLY;
			RenderPassImage rp[] = {
				RenderPassImage::DepthStencil(
					&depth_target,
					RenderPassImage::LoadOp::CLEAR,
					RenderPassImage::StoreOp::STORE,
					ResourceState::DEPTHSTENCIL,
					ResourceState::DEPTHSTENCIL,
					primitiveID_required ? ResourceState::DEPTHSTENCIL : ResourceState::SHADER_RESOURCE_COMPUTE
				),
				RenderPassImage::RenderTarget(
					stereo ? &stereo_rtPrimitiveID_render : &rtPrimitiveID_render,
					RenderPassImage::LoadOp::CLEAR,
					RenderPassImage::StoreOp::STORE,
					ResourceState::SHADER_RESOURCE_COMPUTE,
					ResourceState::SHADER_RESOURCE_COMPUTE
				),
			};
			device->RenderPassBegin(rp, primitiveID_required ? 2 : 1, cmd, stereo ? RenderPassFlags::STEREO : RenderPassFlags::NONE);

			device->EventBegin("Opaque Z-prepass", cmd);
			auto range = wi::profiler::BeginRangeGPU("Z-Prepass", cmd);

			wi::graphics::Rect scissor = GetScissorInternalResolution();
			device->BindScissorRects(1, &scissor, cmd);

			Viewport vp;
			vp.width = (float)depthBuffer_Main.GetDesc().width;
			vp.height = (float)depthBuffer_Main.GetDesc().height;

			if (visibility_main.IsForegroundObjectVisible())
			{
				// Foreground:
				vp.min_depth = 1 - foreground_depth_range;
				vp.max_depth = 1;
				device->BindViewports(1, &vp, cmd);
				wi::renderer::DrawScene(
					visibility_main,
					prepass,
					cmd,
					wi::renderer::DRAWSCENE_OPAQUE |
					wi::renderer::DRAWSCENE_FOREGROUND_ONLY |
					wi::renderer::DRAWSCENE_MAINCAMERA
				);
			}

			// Regular:
			vp.min_depth = 0;
			vp.max_depth = 1;
			device->BindViewports(1, &vp, cmd);
			wi::renderer::DrawScene(
				visibility_main,
				prepass,
				cmd,
				drawscene_flags
			);

			wi::profiler::EndRange(range);
			device->EventEnd(cmd);

			device->RenderPassEnd(cmd);

			if (!primitiveID_required)
			{
				ForEachStereoEye([&](const RenderPath3D& eye) {
					wi::renderer::ResolveDepthMips(
						eye.depthBuffer_Copy,
						eye.depthBuffer_Main,
						visibility_main.IsForegroundObjectVisible() ? foreground_depth_range : 0,
						cmd
					);
				});
				device->Barrier(GPUBarrier::Image(&depth_target, ResourceState::SHADER_RESOURCE_COMPUTE, ResourceState::DEPTHSTENCIL), cmd);
			}

			if (wi::renderer::GetDebugMeshlets())
			{
				wi::renderer::RenderDebugMeshlets(rtPrimitiveID, debugUAV, cmd);
			}

		});

		// Main camera compute effects:
		//	(async compute, parallel to "shadow maps" and "update textures",
		//	must finish before "main scene opaque color pass")
		cmd = device->BeginCommandList(QUEUE_COMPUTE);
		device->WaitCommandList(cmd, cmd_maincamera_prepass);
		CommandList cmd_maincamera_compute_effects = cmd;
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_ComputeEffects(cmd);
			});
		});

		// Occlusion culling:
		CommandList cmd_occlusionculling;
		if (IsOcclusionCullingActive())
		{
			cmd = device->BeginCommandList();
			cmd_occlusionculling = cmd;
			wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {

				GraphicsDevice* device = wi::graphics::GetDevice();

				device->EventBegin("Occlusion Culling", cmd);
				ScopedGPUProfiling("Occlusion Culling", cmd);

				wi::renderer::BindCameraCB(
					*camera,
					camera_previous,
					camera_reflection,
					cmd
				);

				wi::renderer::OcclusionCulling_Reset(visibility_main, cmd); // must be outside renderpass!

				RenderPassImage rp[] = {
					RenderPassImage::DepthStencil(&depthBuffer_Main),
				};
				device->RenderPassBegin(rp, arraysize(rp), &scene->queryHeap, cmd);

				wi::graphics::Rect scissor = GetScissorInternalResolution();
				device->BindScissorRects(1, &scissor, cmd);

				Viewport vp;
				vp.width = (float)depthBuffer_Main.GetDesc().width;
				vp.height = (float)depthBuffer_Main.GetDesc().height;
				device->BindViewports(1, &vp, cmd);

				wi::renderer::OcclusionCulling_Render(*camera, visibility_main, cmd);

				device->RenderPassEnd(cmd);

				wi::renderer::OcclusionCulling_Resolve(visibility_main, cmd); // must be outside renderpass!

				device->EventEnd(cmd);
			});
		}

		// Planar reflections depth prepass:
		if (IsPlanarReflectionActive())
		{
			cmd = device->BeginCommandList();
			wi::jobsystem::Execute(ctx, [cmd, this](wi::jobsystem::JobArgs args) {

				GraphicsDevice* device = wi::graphics::GetDevice();

				const bool stereo = IsStereoPrimary();
				BindCameraCB_Reflection(cmd);

				device->EventBegin("Planar reflections Z-Prepass", cmd);
				auto range = wi::profiler::BeginRangeGPU("Planar Reflections Z-Prepass", cmd);

				RenderPassImage rp[] = {
					RenderPassImage::DepthStencil(
						stereo ? &stereo_depthBuffer_Reflection_render : &depthBuffer_Reflection_render,
						RenderPassImage::LoadOp::CLEAR,
						RenderPassImage::StoreOp::STORE,
						ResourceState::SHADER_RESOURCE,
						ResourceState::DEPTHSTENCIL,
						ResourceState::SHADER_RESOURCE
					)
				};
				device->RenderPassBegin(rp, arraysize(rp), cmd, stereo ? RenderPassFlags::STEREO : RenderPassFlags::NONE);

				Viewport vp;
				vp.width = (float)depthBuffer_Reflection.GetDesc().width;
				vp.height = (float)depthBuffer_Reflection.GetDesc().height;
				vp.min_depth = 0;
				vp.max_depth = 1;
				device->BindViewports(1, &vp, cmd);

				wi::renderer::DrawScene(
					visibility_reflection,
					RENDERPASS_PREPASS_DEPTHONLY,
					cmd,
					wi::renderer::DRAWSCENE_OPAQUE |
					wi::renderer::DRAWSCENE_IMPOSTOR |
					wi::renderer::DRAWSCENE_HAIRPARTICLE |
					wi::renderer::DRAWSCENE_SKIP_PLANAR_REFLECTION_OBJECTS
				);

				device->RenderPassEnd(cmd);

				ForEachStereoEye([&](const RenderPath3D& eye) {
					if (eye.depthBuffer_Reflection_render.desc.sample_count > 1)
					{
						wi::renderer::ResolveMSAADepthBuffer(eye.depthBuffer_Reflection, eye.depthBuffer_Reflection_render, cmd);
					}

					if (scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective())
					{
						wi::renderer::BindCameraCB(eye.camera_reflection, eye.camera_reflection_previous, eye.camera_reflection, cmd);
						wi::renderer::Postprocess_AerialPerspective(
							eye.aerialperspectiveResources_reflection,
							cmd
						);
					}
				});

				wi::profiler::EndRange(range); // Planar Reflections
				device->EventEnd(cmd);

			});
		}

		CommandList cmd_ocean;
		if (ocean_visible)
		{
			// Ocean simulation can be updated async to opaque passes:
			cmd_ocean = device->BeginCommandList(QUEUE_COMPUTE);
			if (cmd_occlusionculling.IsValid())
			{
				// Ocean occlusion culling must be waited
				device->WaitCommandList(cmd_ocean, cmd_occlusionculling);
			}
			wi::renderer::UpdateOcean(visibility_main, cmd_ocean);

			// Copying to readback is done on copy queue to use DMA instead of compute warps:
			CommandList cmd_oceancopy = device->BeginCommandList(QUEUE_COPY);
			device->WaitCommandList(cmd_oceancopy, cmd_ocean);
			wi::renderer::ReadbackOcean(visibility_main, cmd_oceancopy);
		}

		// Shadow maps:
		CommandList cmd_shadowmap;
		if (getShadowsEnabled())
		{
			cmd_shadowmap = device->BeginCommandList();
			cmd = cmd_shadowmap;
			device->WaitCommandList(cmd, cmd_prepareframe_async); // shadow map waits for UpdateRenderDataAsync (particle-shadowmap interaction)
			wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
				wi::renderer::DrawShadowmaps(visibility_main, cmd);
			});
		}

		if (wi::renderer::GetVXGIEnabled() && getSceneUpdateEnabled())
		{
			cmd = device->BeginCommandList();
			wi::jobsystem::Execute(ctx, [cmd, this](wi::jobsystem::JobArgs args) {
				wi::renderer::VXGI_Voxelize(visibility_main, cmd);
			});
		}

		// Updating textures:
		CommandList cmd_updatetextures;
		if (getSceneUpdateEnabled())
		{
			cmd_updatetextures = device->BeginCommandList();
			cmd = cmd_updatetextures;
			device->WaitCommandList(cmd, cmd_prepareframe_async);
			if (cmd_ocean.IsValid())
			{
				device->WaitCommandList(cmd, cmd_ocean);
			}
			wi::jobsystem::Execute(ctx, [cmd, this](wi::jobsystem::JobArgs args) {
				wi::renderer::BindCommonResources(cmd);
				BindCameraCB_Shared(cmd);
				wi::renderer::RefreshLightmaps(*scene, cmd);
				wi::renderer::RefreshEnvProbes(visibility_main, cmd);
				wi::renderer::PaintDecals(*scene, cmd);
			});
		}

		// Planar reflections color pass:
		if (IsPlanarReflectionActive())
		{
			cmd = device->BeginCommandList();
			wi::jobsystem::Execute(ctx, [cmd, this](wi::jobsystem::JobArgs args) {

				GraphicsDevice* device = wi::graphics::GetDevice();

				const bool stereo = IsStereoPrimary();
				ForEachStereoEye([&](const RenderPath3D& eye) {
					wi::renderer::BindCameraCB(eye.camera_reflection, eye.camera_reflection_previous, eye.camera_reflection, cmd);
					wi::renderer::ComputeTiledLightCulling(
						eye.tiledLightResources_planarReflection,
						visibility_reflection,
						Texture(),
						cmd
					);
				});
				BindCameraCB_Reflection(cmd);
				const Texture* color_target = stereo ? &stereo_rtReflection_render : &rtReflection_render;
				const Texture* depth_target = stereo ? &stereo_depthBuffer_Reflection_render : &depthBuffer_Reflection_render;
				const RenderPassFlags pass_flags = stereo ? RenderPassFlags::STEREO : RenderPassFlags::NONE;

				device->EventBegin("Planar reflections", cmd);
				auto range = wi::profiler::BeginRangeGPU("Planar Reflections", cmd);

				if (depthBuffer_Reflection_render.desc.sample_count > 1)
				{
					RenderPassImage rp[] = {
						RenderPassImage::RenderTarget(
							color_target,
							RenderPassImage::LoadOp::CLEAR,
							RenderPassImage::StoreOp::DONTCARE,
							ResourceState::RENDERTARGET,
							ResourceState::RENDERTARGET
						),
						RenderPassImage::Resolve(stereo ? &stereo_rtReflection : &rtReflection),
						RenderPassImage::DepthStencil(
							depth_target,
							RenderPassImage::LoadOp::LOAD,
							RenderPassImage::StoreOp::STORE,
							ResourceState::SHADER_RESOURCE,
							ResourceState::DEPTHSTENCIL,
							ResourceState::SHADER_RESOURCE
						),
					};
					device->RenderPassBegin(rp, arraysize(rp), cmd, pass_flags);
				}
				else
				{
					RenderPassImage rp[] = {
						RenderPassImage::RenderTarget(
							color_target,
							RenderPassImage::LoadOp::CLEAR,
							RenderPassImage::StoreOp::STORE,
							ResourceState::SHADER_RESOURCE,
							ResourceState::SHADER_RESOURCE
						),
						RenderPassImage::DepthStencil(
							depth_target,
							RenderPassImage::LoadOp::LOAD,
							RenderPassImage::StoreOp::STORE,
							ResourceState::SHADER_RESOURCE,
							ResourceState::DEPTHSTENCIL,
							ResourceState::SHADER_RESOURCE
						),
					};
					device->RenderPassBegin(rp, arraysize(rp), cmd, pass_flags);
				}

				Viewport vp;
				vp.width = (float)depthBuffer_Reflection_render.GetDesc().width;
				vp.height = (float)depthBuffer_Reflection_render.GetDesc().height;
				vp.min_depth = 0;
				vp.max_depth = 1;
				device->BindViewports(1, &vp, cmd);

				wi::renderer::DrawScene(
					visibility_reflection,
					RENDERPASS_MAIN,
					cmd,
					wi::renderer::DRAWSCENE_OPAQUE |
					wi::renderer::DRAWSCENE_IMPOSTOR |
					wi::renderer::DRAWSCENE_HAIRPARTICLE |
					wi::renderer::DRAWSCENE_SKIP_PLANAR_REFLECTION_OBJECTS
				);
				wi::renderer::DrawSky(*scene, cmd);
				wi::renderer::DrawScene(
					visibility_reflection,
					RENDERPASS_MAIN,
					cmd,
					wi::renderer::DRAWSCENE_TRANSPARENT |
					wi::renderer::DRAWSCENE_SKIP_PLANAR_REFLECTION_OBJECTS
				); // separate renderscene, to be drawn after opaque and transparent sort order

				const bool aerial_perspective = scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective();
				if (aerial_perspective && !stereo)
				{
					// Blend Aerial Perspective on top:
					device->EventBegin("Aerial Perspective Reflection Blend", cmd);
					wi::image::Params fx;
					fx.enableFullScreen();
					fx.blendFlag = BLENDMODE_PREMULTIPLIED;
					wi::image::Draw(&aerialperspectiveResources_reflection.texture_output, fx, cmd);
					device->EventEnd(cmd);
				}

				if (!stereo)
				{
					// (their shaders don't know the eyes)
					wi::renderer::DrawSoftParticles(visibility_reflection, false, cmd);
					wi::renderer::DrawSpritesAndFonts(*scene, camera_reflection, false, cmd);
				}

				device->RenderPassEnd(cmd);

				if (aerial_perspective && stereo)
				{
					// The eyes have different textures, so it is blended for each of them:
					ForEachStereoEye([&](const RenderPath3D& eye) {
						RenderPassImage rp[] = {
							RenderPassImage::RenderTarget(&eye.rtReflection, RenderPassImage::LoadOp::LOAD),
						};
						device->RenderPassBegin(rp, arraysize(rp), cmd);
						device->BindViewports(1, &vp, cmd);
						wi::image::Params fx;
						fx.enableFullScreen();
						fx.blendFlag = BLENDMODE_PREMULTIPLIED;
						wi::image::Draw(&eye.aerialperspectiveResources_reflection.texture_output, fx, cmd);
						device->RenderPassEnd(cmd);
					});
				}

				wi::profiler::EndRange(range); // Planar Reflections
				device->EventEnd(cmd);
			});
		}

		// Main camera opaque color pass:
		cmd = device->BeginCommandList();
		device->WaitCommandList(cmd, cmd_maincamera_compute_effects);
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {

			GraphicsDevice* device = wi::graphics::GetDevice();
			device->EventBegin("Opaque Scene", cmd);

			const bool stereo = IsStereoPrimary();

			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_OpaquePrepare(cmd);
			});

			// Geometry is rendered for both eyes at once in stereo mode:
			BindCameraCB_Geometry(cmd);

			Viewport vp;
			vp.width = (float)depthBuffer_Main.GetDesc().width;
			vp.height = (float)depthBuffer_Main.GetDesc().height;
			device->BindViewports(1, &vp, cmd);

			wi::graphics::Rect scissor = GetScissorInternalResolution();
			device->BindScissorRects(1, &scissor, cmd);

			RenderPassImage rp[4] = {};
			const uint32_t rp_count = GetOpaqueRenderPassImages(rp, stereo);
			device->RenderPassBegin(rp, rp_count, cmd, RenderPassFlags::ALLOW_UAV_WRITES | (stereo ? RenderPassFlags::STEREO : RenderPassFlags::NONE));

			if (visibility_shading_in_compute)
			{
				// In visibility compute shading, the impostors must still be drawn using rasterization:
				wi::renderer::DrawScene(
					visibility_main,
					RENDERPASS_MAIN,
					cmd,
					wi::renderer::DRAWSCENE_IMPOSTOR
				);
			}
			else
			{
				auto range = wi::profiler::BeginRangeGPU("Opaque Scene", cmd);

				if (visibility_main.IsForegroundObjectVisible())
				{
					// Foreground:
					vp.min_depth = 1 - foreground_depth_range;
					vp.max_depth = 1;
					device->BindViewports(1, &vp, cmd);
					wi::renderer::DrawScene(
						visibility_main,
						RENDERPASS_MAIN,
						cmd,
						wi::renderer::DRAWSCENE_OPAQUE |
						wi::renderer::DRAWSCENE_FOREGROUND_ONLY |
						wi::renderer::DRAWSCENE_MAINCAMERA
					);
				}

				// Regular:
				vp.min_depth = 0;
				vp.max_depth = 1;
				device->BindViewports(1, &vp, cmd);
				wi::renderer::DrawScene(
					visibility_main,
					RENDERPASS_MAIN,
					cmd,
					drawscene_flags
				);
				wi::profiler::EndRange(range); // Opaque Scene
			}

			wi::renderer::DrawSky(*scene, cmd, false); // Note: volumetric cloud sampling disabled in sky shader, instead the postprocess will be used for a high quality effect

			if (!stereo)
			{
				RenderOutline(cmd);
			}

			device->RenderPassEnd(cmd);

			if (stereo && getOutlineEnabled())
			{
				// The outline is a full screen effect that has different source textures for the eyes, so it can't be drawn in the stereo render pass:
				ForEachStereoEye([&](const RenderPath3D& eye) {
					eye.BindCameraCB_Eye(cmd);
					RenderPassImage rp_outline[4] = {};
					const uint32_t rp_outline_count = eye.GetOpaqueRenderPassImages(rp_outline, false);
					rp_outline[0].loadop = RenderPassImage::LoadOp::LOAD;
					device->RenderPassBegin(rp_outline, rp_outline_count, cmd);
					device->BindViewports(1, &vp, cmd);
					eye.RenderOutline(cmd);
					device->RenderPassEnd(cmd);
				});
			}


			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_OpaqueFinish(cmd);
			});

			device->EventEnd(cmd);
		});

		CommandList cmd_weathereffect;
		if (scene->weather.IsVolumetricClouds() || (scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective()))
		{
			// Weather effects will be running async to opaque scene shading pass:
			cmd_weathereffect = device->BeginCommandList(QUEUE_COMPUTE);
			cmd = cmd_weathereffect;
			if (cmd_updatetextures.IsValid())
			{
				// delay after update textures phase to balance with opaque pass
				device->WaitCommandList(cmd_weathereffect, cmd_updatetextures);
			}
			else if (cmd_shadowmap.IsValid())
			{
				// wait for shadow maps is required for shadow receiver volumetric clouds or aerial perspective
				device->WaitCommandList(cmd_weathereffect, cmd_shadowmap);
			}
			wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_WeatherEffects(cmd);
			});
			});
		}

		// Opaque color part 2 - blend weather effects or resolve MSAA:
		if (cmd_weathereffect.IsValid() || getMSAASampleCount() > 1)
		{
			cmd = device->BeginCommandList();
			if (cmd_weathereffect.IsValid())
			{
				device->WaitCommandList(cmd, cmd_weathereffect);
			}
			wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_OpaqueResolve(cmd);
			});
			});
		}

		if (scene->terrains.GetCount() > 0)
		{
			CommandList cmd_allocation_tilerequest = device->BeginCommandList(QUEUE_COMPUTE);
			device->WaitCommandList(cmd_allocation_tilerequest, cmd); // wait for opaque scene
			wi::jobsystem::Execute(ctx, [this, cmd_allocation_tilerequest](wi::jobsystem::JobArgs args) {
				for (size_t i = 0; i < scene->terrains.GetCount(); ++i)
				{
					scene->terrains[i].AllocateVirtualTextureTileRequestsGPU(cmd_allocation_tilerequest);
				}
			});

			CommandList cmd_writeback_tilerequest = device->BeginCommandList(QUEUE_COPY);
			device->WaitCommandList(cmd_writeback_tilerequest, cmd_allocation_tilerequest);
			wi::jobsystem::Execute(ctx, [this, cmd_writeback_tilerequest](wi::jobsystem::JobArgs args) {
				for (size_t i = 0; i < scene->terrains.GetCount(); ++i)
				{
					scene->terrains[i].WritebackTileRequestsGPU(cmd_writeback_tilerequest);
				}
			});
		}

		// Transparents, post processes, etc:
		cmd = device->BeginCommandList();
		if (cmd_ocean.IsValid())
		{
			device->WaitCommandList(cmd, cmd_ocean);
		}
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderEye_Transparents(cmd);
			});
		});

		RenderCameraComponents(ctx);

		CommandList cmd_postprocess = device->BeginCommandList();
		cmd = cmd_postprocess;
		if (video_cmd.IsValid())
		{
			device->WaitCommandList(cmd, video_cmd);
		}
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			ForEachStereoEye([&](const RenderPath3D& eye) {
				eye.RenderPostprocessChain(cmd);
			});

			for (size_t i = 0; i < scene->videos.GetCount(); ++i)
			{
				wi::scene::VideoComponent& video = scene->videos[i];
				wi::video::ResolveVideoToRGB(&video.videoinstance, cmd);
			}

			GraphicsDevice* device = wi::graphics::GetDevice();
			ForEachStereoEye([&](const RenderPath3D& eye) {
				device->Barrier(GPUBarrier::Image(&eye.debugUAV, ResourceState::UNORDERED_ACCESS, eye.debugUAV.desc.layout), cmd);
			});
		});

		cmd = device->BeginCommandList(QUEUE_COPY);
		device->WaitCommandList(cmd, cmd_postprocess);
		wi::jobsystem::Execute(ctx, [this, cmd](wi::jobsystem::JobArgs args) {
			wi::renderer::TextureStreamingReadbackCopy(*scene, cmd);
		});

		RenderPath2D::Render();

		wi::jobsystem::Wait(ctx);

		ForEachStereoEye([&](const RenderPath3D& eye) {
			eye.first_frame = false;
		});
	}

	void RenderPath3D::Compose(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();
		device->EventBegin("RenderPath3D::Compose", cmd);

		wi::image::Params fx;
		fx.blendFlag = BLENDMODE_OPAQUE;
		fx.quality = wi::image::QUALITY_LINEAR;
		fx.enableFullScreen();

		wi::image::Draw(&GetRenderResult3D(), fx, cmd);

		if (
			wi::renderer::GetDebugLightCulling() ||
			wi::renderer::GetVariableRateShadingClassificationDebug() ||
			wi::renderer::GetSurfelGIDebugEnabled() ||
			wi::renderer::GetDebugMeshlets()
			)
		{
			fx.enableFullScreen();
			fx.blendFlag = BLENDMODE_PREMULTIPLIED;
			wi::image::Draw(&debugUAV, fx, cmd);
		}

		device->EventEnd(cmd);

		RenderPath2D::Compose(cmd);
	}

	void RenderPath3D::Stop()
	{
		DeleteGPUResources();
	}

	void RenderPath3D::Start()
	{
		ResizeBuffers();
	}

	void RenderPath3D::RenderAO(CommandList cmd) const
	{
		if (rtAO.IsValid())
		{
			GetDevice()->Barrier(GPUBarrier::Aliasing(&rtParticleDistortion, &rtAO), cmd);
		}

		if (getAOEnabled())
		{
			switch (getAO())
			{
			case AO_SSAO:
				wi::renderer::Postprocess_SSAO(
					ssaoResources,
					rtAO,
					cmd,
					getAORange(),
					getAOSampleCount(),
					getAOPower()
				);
				break;
			case AO_HBAO:
				wi::renderer::Postprocess_HBAO(
					ssaoResources,
					*camera,
					rtAO,
					cmd,
					getAOPower()
				);
				break;
			case AO_MSAO:
				wi::renderer::Postprocess_MSAO(
					msaoResources,
					*camera,
					rtAO,
					cmd,
					getAOPower()
				);
				break;
			case AO_RTAO:
				wi::renderer::Postprocess_RTAO(
					rtaoResources,
					*scene,
					depthBuffer_Copy,
					rtAO,
					cmd,
					getAORange(),
					getAOPower()
				);
				break;
			case AO_DISABLED:
				break;
			}
		}
	}
	void RenderPath3D::RenderSSR(CommandList cmd) const
	{
		if (getSSREnabled() && !getRaytracedReflectionEnabled())
		{
			wi::renderer::Postprocess_SSR(
				ssrResources,
				rtSceneCopy,
				rtSSR,
				cmd,
				getReflectionRoughnessCutoff()
			);
		}
	}
	void RenderPath3D::RenderSSGI(CommandList cmd) const
	{
		if (getSSGIEnabled())
		{
			wi::renderer::Postprocess_SSGI(
				ssgiResources,
				rtSceneCopy,
				depthBuffer_Copy,
				visibilityResources.texture_normal_roughness,
				rtSSGI,
				cmd,
				getSSGIDepthRejection()
			);
		}
	}
	void RenderPath3D::RenderOutline(CommandList cmd) const
	{
		if (getOutlineEnabled())
		{
			wi::renderer::Postprocess_Outline(
				rtOutlineSource,
				cmd,
				getOutlineThreshold(),
				getOutlineThickness(),
				getOutlineColor()
			);
		}
	}
	float RenderPath3D::GetLightShaftsAngularFade(float sunDotCamera)
	{
		// The radial blur starts at the place of the sun on the screen. When the sun is far to the side, that place is far
		//	outside of the screen (or the projection breaks down near 90 degrees), and the blur smears the bright sky and
		//	clouds across the image in a pattern that stays on the screen while the view turns. The time based fade of
		//	the shafts lags behind a turning head, so they also fade with the angle immediately: full strength within
		//	about 50 degrees from the view direction, nothing beyond about 70 degrees.
		return wi::math::saturate((sunDotCamera - 0.35f) / (0.65f - 0.35f));
	}

	void RenderPath3D::RenderLightShafts(CommandList cmd) const
	{
		const XMVECTOR sunDirection = XMLoadFloat3(&scene->weather.sunDirection);
		const float sunDotCamera = XMVectorGetX(XMVector3Dot(sunDirection, camera->GetAt()));

		if (getLightShaftsEnabled() && GetLightShaftsAngularFade(sunDotCamera) > 0)
		{
			constexpr float fadeThreshold = 0.25f;

			// Calculate target fade factor based on sun-camera angle
			float targetFadeFactor = 0.0f;
			if (sunDotCamera > 0.25)
			{
				targetFadeFactor = 1.0f;
			}

			float fadeSpeed = getLightShaftsFadeSpeed();
			if (targetFadeFactor < lightShaftsFadeFactor)
			{
				// Adaptive fade-out: accelerate as we approach the cutoff threshold
				const float normalizedDistance = wi::math::saturate(sunDotCamera / fadeThreshold);
				constexpr float fadeOutMultiplier = 13.0f; // Multiplier for fast fade-out

				// When normalizedDistance is 1.0 (at threshold): slow fade (fadeSpeed)
				// When normalizedDistance is 0.0 (cutoff): very fast fade (fadeOutSpeedMax)
				fadeSpeed = wi::math::Lerp(fadeSpeed * fadeOutMultiplier, fadeSpeed, normalizedDistance);
			}

			lightShaftsFadeFactor = wi::math::Lerp(lightShaftsFadeFactor, targetFadeFactor, 1.0f - exp(-fadeSpeed * scene->dt));

			GraphicsDevice* device = wi::graphics::GetDevice();

			device->EventBegin("Light Shafts", cmd);

			const Texture* texture_fullres = nullptr;

			// Render sun stencil cutout:
			{
				if (getMSAASampleCount() > 1)
				{
					RenderPassImage rp[] = {
						RenderPassImage::RenderTarget(&rtSun[0], RenderPassImage::LoadOp::CLEAR, RenderPassImage::StoreOp::DONTCARE),
						RenderPassImage::Resolve(&rtSun_resolved),
						RenderPassImage::DepthStencil(
							&depthBuffer_Main,
							RenderPassImage::LoadOp::LOAD,
							RenderPassImage::StoreOp::STORE,
							ResourceState::DEPTHSTENCIL,
							ResourceState::DEPTHSTENCIL,
							ResourceState::DEPTHSTENCIL
						),
					};
					device->RenderPassBegin(rp, arraysize(rp), cmd);
					texture_fullres = &rtSun_resolved;
				}
				else
				{
					RenderPassImage rp[] = {
						RenderPassImage::DepthStencil(
							&depthBuffer_Main,
							RenderPassImage::LoadOp::LOAD,
							RenderPassImage::StoreOp::STORE,
							ResourceState::DEPTHSTENCIL,
							ResourceState::DEPTHSTENCIL,
							ResourceState::DEPTHSTENCIL
						),
						RenderPassImage::RenderTarget(&rtSun[0], RenderPassImage::LoadOp::CLEAR),
					};
					device->RenderPassBegin(rp, arraysize(rp), cmd);
					texture_fullres = &rtSun[0];
				}

				Viewport vp;
				vp.width = (float)depthBuffer_Main.GetDesc().width;
				vp.height = (float)depthBuffer_Main.GetDesc().height;
				device->BindViewports(1, &vp, cmd);

				wi::graphics::Rect scissor = GetScissorInternalResolution();
				device->BindScissorRects(1, &scissor, cmd);

				wi::renderer::DrawSun(cmd);

				device->RenderPassEnd(cmd);
			}

			// Radial blur on the sun:
			{
				XMVECTOR sunPos = XMVector3Project(camera->GetEye() + sunDirection * camera->zFarP, 0, 0,
					1.0f, 1.0f, 0.1f, 1.0f,
					camera->GetProjection(), camera->GetView(), XMMatrixIdentity());
				{
					// Downsample to low res first:
					wi::renderer::Postprocess_Downsample4x(*texture_fullres, rtSun[2], cmd);

					XMFLOAT2 sun;
					XMStoreFloat2(&sun, sunPos);
					wi::renderer::Postprocess_LightShafts(
						rtSun[2],
						rtSun[1],
						cmd,
						sun,
						getLightShaftsStrength()
					);
				}
			}
			device->EventEnd(cmd);
		}
	}
	void RenderPath3D::RenderVolumetrics(CommandList cmd) const
	{
		if (getVolumeLightsEnabled() && visibility_main.IsRequestedVolumetricLights())
		{
			auto range = wi::profiler::BeginRangeGPU("Volumetric Lights", cmd);

			GraphicsDevice* device = wi::graphics::GetDevice();

			RenderPassImage rp[] = {
				RenderPassImage::RenderTarget(&rtVolumetricLights, RenderPassImage::LoadOp::CLEAR),
			};
			device->RenderPassBegin(rp, arraysize(rp), cmd);

			Viewport vp;
			vp.width = (float)rtVolumetricLights.GetDesc().width;
			vp.height = (float)rtVolumetricLights.GetDesc().height;
			device->BindViewports(1, &vp, cmd);

			wi::renderer::DrawVolumeLights(visibility_main, cmd);

			device->RenderPassEnd(cmd);

			wi::profiler::EndRange(range);
		}
	}
	void RenderPath3D::RenderSceneMIPChain(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		auto range = wi::profiler::BeginRangeGPU("Scene MIP Chain", cmd);
		device->EventBegin("RenderSceneMIPChain", cmd);

		{
			GPUBarrier barriers[] = {
				GPUBarrier::Aliasing(&rtPrimitiveID, &rtSceneCopy_tmp),
				GPUBarrier::Image(&rtSceneCopy_tmp, rtSceneCopy_tmp.desc.layout, ResourceState::UNORDERED_ACCESS),
			};
			device->Barrier(barriers, arraysize(barriers), cmd);
			device->ClearUAV(&rtSceneCopy_tmp, 0, cmd);
		}

		wi::renderer::Postprocess_Downsample4x(rtMain, rtSceneCopy, cmd);

		device->Barrier(GPUBarrier::Image(&rtSceneCopy_tmp, ResourceState::UNORDERED_ACCESS, rtSceneCopy_tmp.desc.layout), cmd);

		wi::renderer::MIPGEN_OPTIONS mipopt;
		mipopt.gaussian_temp = &rtSceneCopy_tmp;
		wi::renderer::GenerateMipChain(rtSceneCopy, wi::renderer::MIPGENFILTER_GAUSSIAN, cmd, mipopt);

		device->Barrier(GPUBarrier::Aliasing(&rtSceneCopy_tmp, &rtPrimitiveID), cmd);

		device->EventEnd(cmd);
		wi::profiler::EndRange(range);
	}
	void RenderPath3D::RenderTransparents(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		// Water ripple rendering:
		if (!scene->waterRipples.empty())
		{
			device->Barrier(GPUBarrier::Aliasing(&rtParticleDistortion, &rtWaterRipple), cmd);
			RenderPassImage rp[] = {
				RenderPassImage::RenderTarget(&rtWaterRipple, RenderPassImage::LoadOp::CLEAR),
			};
			device->RenderPassBegin(rp, arraysize(rp), cmd);

			Viewport vp;
			vp.width = (float)rtWaterRipple.GetDesc().width;
			vp.height = (float)rtWaterRipple.GetDesc().height;
			device->BindViewports(1, &vp, cmd);

			wi::renderer::DrawWaterRipples(visibility_main, cmd);
			device->RenderPassEnd(cmd);
		}

		if (getFSR2Enabled())
		{
			// Save the pre-alpha for FSR2 reactive mask:
			//	Note that rtFSR temp resource is always larger or equal to rtMain, so CopyTexture is used instead of CopyResource!
			GPUBarrier barriers[] = {
				GPUBarrier::Image(&rtMain, rtMain.desc.layout, ResourceState::COPY_SRC),
				GPUBarrier::Image(&rtFSR[1], rtFSR->desc.layout, ResourceState::COPY_DST),
			};
			device->Barrier(barriers, arraysize(barriers), cmd);
			device->CopyTexture(
				&rtFSR[1], 0, 0, 0, 0, 0,
				&rtMain, 0, 0,
				cmd
			);
			for (int i = 0; i < arraysize(barriers); ++i)
			{
				std::swap(barriers[i].image.layout_before, barriers[i].image.layout_after);
			}
			device->Barrier(barriers, arraysize(barriers), cmd);
		}

		wi::renderer::UpdateGaussianSplatsForCamera(*scene, *camera, cmd);

		wi::graphics::Rect scissor = GetScissorInternalResolution();
		device->BindScissorRects(1, &scissor, cmd);

		Viewport vp;
		vp.width = (float)depthBuffer_Main.GetDesc().width;
		vp.height = (float)depthBuffer_Main.GetDesc().height;
		vp.min_depth = 0;
		vp.max_depth = 1;
		device->BindViewports(1, &vp, cmd);

		RenderPassImage rp[4];
		uint32_t rp_count = 0;
		if (getMSAASampleCount() > 1)
		{
			rp[rp_count++] = RenderPassImage::RenderTarget(&rtMain_render, RenderPassImage::LoadOp::LOAD);
			rp[rp_count++] = RenderPassImage::Resolve(&rtMain);
			rp[rp_count++] = RenderPassImage::DepthStencil(
				&depthBuffer_Main,
				RenderPassImage::LoadOp::LOAD,
				RenderPassImage::StoreOp::STORE,
				ResourceState::DEPTHSTENCIL,
				ResourceState::DEPTHSTENCIL,
				ResourceState::DEPTHSTENCIL
			);
		}
		else
		{

			rp[rp_count++] = RenderPassImage::RenderTarget(&rtMain_render, RenderPassImage::LoadOp::LOAD);
			rp[rp_count++] = RenderPassImage::DepthStencil(
				&depthBuffer_Main,
				RenderPassImage::LoadOp::LOAD,
				RenderPassImage::StoreOp::STORE,
				ResourceState::DEPTHSTENCIL,
				ResourceState::DEPTHSTENCIL,
				ResourceState::DEPTHSTENCIL
			);
		}

		// Draw only the ocean first, fog and lightshafts will be blended on top:
		if (ocean_visible)
		{
			device->EventBegin("Copy scene tex only mip0 for ocean", cmd);
			wi::renderer::Postprocess_Downsample4x(rtMain, rtSceneCopy, cmd);
			device->EventEnd(cmd);

			device->RenderPassBegin(rp, rp_count, cmd);

			wi::renderer::DrawScene(
				visibility_main,
				RENDERPASS_MAIN,
				cmd,
				wi::renderer::DRAWSCENE_OCEAN
			);

			// Blend the volumetric clouds on top of ocean if they will NOT be refracted by ocean:
			if (scene->weather.IsVolumetricClouds() && ocean_behind_clouds)
			{
				wi::renderer::Postprocess_VolumetricClouds_Upsample(volumetriccloudResources, cmd);
			}

			device->RenderPassEnd(cmd);
		}

		if (visibility_main.IsTransparentsVisible())
		{
			RenderSceneMIPChain(cmd);
		}

		if (rtFoveation.IsValid())
		{
			rp[rp_count++] = RenderPassImage::ShadingRateSource(&rtFoveation);
		}
		const uint32_t reflector_query = device->GetBufferIndex();
		const bool count_reflector = reflector_queries.IsValid() && visibility_main.IsTransparentsVisible();
		if (count_reflector)
		{
			device->QueryReset(&reflector_queries, reflector_query, 1, cmd);
		}
		device->RenderPassBegin(rp, rp_count, count_reflector ? &reflector_queries : nullptr, cmd);
		device->BindShadingRate(ShadingRate::RATE_1X1, cmd, ShadingRate::RATE_1X1); // only the water and the particles use the image

		// Transparent scene
		if (visibility_main.IsTransparentsVisible())
		{
			auto range = wi::profiler::BeginRangeGPU("Transparent Scene", cmd);
			device->EventBegin("Transparent Scene", cmd);

			// Regular:
			vp.min_depth = 0;
			vp.max_depth = 1;
			device->BindViewports(1, &vp, cmd);
			if (count_reflector)
			{
				device->QueryBegin(&reflector_queries, reflector_query, cmd);
			}
			wi::renderer::DrawScene(
				visibility_main,
				RENDERPASS_MAIN,
				cmd,
				wi::renderer::DRAWSCENE_TRANSPARENT |
				wi::renderer::DRAWSCENE_TESSELLATION |
				wi::renderer::DRAWSCENE_MAINCAMERA
			);
			if (count_reflector)
			{
				device->QueryEnd(&reflector_queries, reflector_query, cmd);
				reflector_counted[reflector_query] = true;
			}

			if (visibility_main.IsForegroundObjectVisible())
			{
				// Foreground:
				vp.min_depth = 1 - foreground_depth_range;
				vp.max_depth = 1;
				device->BindViewports(1, &vp, cmd);
				wi::renderer::DrawScene(
					visibility_main,
					RENDERPASS_MAIN,
					cmd,
					wi::renderer::DRAWSCENE_TRANSPARENT |
					wi::renderer::DRAWSCENE_FOREGROUND_ONLY |
					wi::renderer::DRAWSCENE_MAINCAMERA
				);
			}

			// Reset normal viewport:
			vp.min_depth = 0;
			vp.max_depth = 1;
			device->BindViewports(1, &vp, cmd);

			device->EventEnd(cmd);
			wi::profiler::EndRange(range); // Transparent Scene
		}

		device->BindShadingRate(ShadingRate::RATE_1X1, cmd, ShadingRate::RATE_1X1);
		wi::renderer::DrawDebugWorld(*scene, *camera, *this, cmd);

		wi::renderer::DrawWireframeOverlay(visibility_main, wi::enums::RENDERPASS_MAIN, cmd);

		wi::renderer::DrawLightVisualizers(visibility_main, cmd);

		wi::renderer::DrawSoftParticles(visibility_main, false, cmd);
		device->BindShadingRate(ShadingRate::RATE_1X1, cmd, ShadingRate::RATE_1X1);
		wi::renderer::DrawGaussianSplats(*scene, *camera, cmd);
		wi::renderer::DrawSpritesAndFonts(*scene, *camera, false, cmd);

		if (getVolumeLightsEnabled() && visibility_main.IsRequestedVolumetricLights())
		{
			device->EventBegin("Contribute Volumetric Lights", cmd);
			wi::renderer::Postprocess_Upsample_Bilateral(
				rtVolumetricLights,
				depthBuffer_Copy,
				rtMain,
				cmd,
				true,
				1.5f
			);
			device->EventEnd(cmd);
		}

		XMVECTOR sunDirection = XMLoadFloat3(&scene->weather.sunDirection);
		const float lightShaftsAngularFade = GetLightShaftsAngularFade(XMVectorGetX(XMVector3Dot(sunDirection, camera->GetAt())));
		if (getLightShaftsEnabled() && lightShaftsAngularFade > 0)
		{
			device->EventBegin("Contribute LightShafts", cmd);
			wi::image::Params fx;
			fx.enableFullScreen();
			fx.blendFlag = BLENDMODE_ADDITIVE;
			fx.opacity = lightShaftsFadeFactor * lightShaftsAngularFade;
			wi::image::Draw(&rtSun[1], fx, cmd);
			device->EventEnd(cmd);
		}

		if (getLensFlareEnabled())
		{
			wi::renderer::DrawLensFlares(
				visibility_main,
				cmd
			);
		}

		device->RenderPassEnd(cmd);

		if (count_reflector)
		{
			device->QueryResolve(&reflector_queries, reflector_query, 1, &reflector_samples[reflector_query], 0, cmd);
		}

		// Distortion particles:
		auto range_distortion = wi::profiler::BeginRangeGPU("Distortion and Scene Copy", cmd);
		{
			if (rtWaterRipple.IsValid())
			{
				device->Barrier(GPUBarrier::Aliasing(&rtWaterRipple, &rtParticleDistortion), cmd);
			}

			if (getMSAASampleCount() > 1)
			{
				RenderPassImage rp[] = {
					RenderPassImage::RenderTarget(&rtParticleDistortion_render, RenderPassImage::LoadOp::CLEAR),
					RenderPassImage::Resolve(&rtParticleDistortion),
					RenderPassImage::DepthStencil(
						&depthBuffer_Main,
						RenderPassImage::LoadOp::LOAD,
						RenderPassImage::StoreOp::STORE,
						ResourceState::DEPTHSTENCIL,
						ResourceState::DEPTHSTENCIL,
						ResourceState::DEPTHSTENCIL
					),
				};
				device->RenderPassBegin(rp, arraysize(rp), cmd);
			}
			else
			{
				RenderPassImage rp[] = {
					RenderPassImage::RenderTarget(&rtParticleDistortion, RenderPassImage::LoadOp::CLEAR),
					RenderPassImage::DepthStencil(
						&depthBuffer_Main,
						RenderPassImage::LoadOp::LOAD,
						RenderPassImage::StoreOp::STORE,
						ResourceState::DEPTHSTENCIL,
						ResourceState::DEPTHSTENCIL,
						ResourceState::DEPTHSTENCIL
					),
				};
				device->RenderPassBegin(rp, arraysize(rp), cmd);
			}

			Viewport vp;
			vp.width = (float)rtParticleDistortion.GetDesc().width;
			vp.height = (float)rtParticleDistortion.GetDesc().height;
			device->BindViewports(1, &vp, cmd);

			wi::renderer::DrawSoftParticles(visibility_main, true, cmd);
			wi::renderer::DrawSpritesAndFonts(*scene, *camera, true, cmd);

			device->RenderPassEnd(cmd);
		}

		wi::renderer::Postprocess_Downsample4x(rtMain, rtSceneCopy, cmd);
		wi::profiler::EndRange(range_distortion);
	}
	void RenderPath3D::RenderPostprocessChain(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		wi::renderer::BindCommonResources(cmd);
		wi::renderer::BindCameraCB(*camera, camera_previous, camera_reflection, cmd);

		const Texture* rt_first = nullptr; // not ping-ponged with read / write
		const Texture* rt_read = &rtMain;
		const Texture* rt_write = &rtPostprocess;

		// rtPostprocess aliasing transition:
		device->Barrier(GPUBarrier::Aliasing(&rtPrimitiveID, &rtPostprocess), cmd);

		// 1.) HDR post process chain
		{
			if (getFSR2Enabled() && fsr2Resources.IsValid())
			{
				wi::renderer::Postprocess_FSR2(
					fsr2Resources,
					*camera,
					rtFSR[1],
					*rt_read,
					depthBuffer_Copy,
					rtVelocity,
					rtFSR[0],
					cmd,
					scene->dt,
					getFSR2Sharpness()
				);

				// rebind these, because FSR2 binds other things to those constant buffers:
				wi::renderer::BindCameraCB(
					*camera,
					camera_previous,
					camera_reflection,
					cmd
				);
				wi::renderer::BindCommonResources(cmd);

				rt_read = &rtFSR[0];
				rt_write = &rtFSR[1];
			}
			else if (wi::renderer::GetTemporalAAEnabled() && !wi::renderer::GetTemporalAADebugEnabled() && temporalAAResources.IsValid() && wi::renderer::GetWireframeMode() == wi::renderer::WIREFRAME_DISABLED)
			{
				wi::renderer::Postprocess_TemporalAA(
					temporalAAResources,
					*rt_read,
					cmd
				);
				rt_first = temporalAAResources.GetCurrent();
			}
			if (scene->weather.IsOceanEnabled())
			{
				wi::renderer::Postprocess_Underwater(
					rt_first == nullptr ? *rt_read : *rt_first,
					*rt_write,
					cmd
				);

				rt_first = nullptr;
				std::swap(rt_read, rt_write);
			}

			for (auto& x : custom_post_processes)
			{
				if (x.stage == CustomPostprocess::Stage::BeforeTonemap)
				{
					wi::renderer::Postprocess_Custom(
						x.computeshader,
						rt_first == nullptr ? *rt_read : *rt_first,
						*rt_write,
						cmd,
						x.params0,
						x.params1,
						x.name.c_str()
					);

					rt_first = nullptr;
					std::swap(rt_read, rt_write);
				}
			}

			if (getDepthOfFieldEnabled() && camera->aperture_size > 0.001f && getDepthOfFieldStrength() > 0.001f && depthoffieldResources.IsValid())
			{
				wi::renderer::Postprocess_DepthOfField(
					depthoffieldResources,
					rt_first == nullptr ? *rt_read : *rt_first,
					*rt_write,
					cmd,
					getDepthOfFieldStrength()
				);

				rt_first = nullptr;
				std::swap(rt_read, rt_write);
			}

			if (getMotionBlurEnabled() && getMotionBlurStrength() > 0 && motionblurResources.IsValid())
			{
				wi::renderer::Postprocess_MotionBlur(
					scene->dt,
					motionblurResources,
					rt_first == nullptr ? *rt_read : *rt_first,
					*rt_write,
					cmd,
					getMotionBlurStrength()
				);

				rt_first = nullptr;
				std::swap(rt_read, rt_write);
			}
		}

		// 2.) Tone mapping HDR -> LDR
		{
			// Bloom and eye adaption is not part of post process "chain",
			//	because they will be applied to the screen in tonemap
			if (getEyeAdaptionEnabled())
			{
				wi::renderer::ComputeLuminance(
					luminanceResources,
					rt_first == nullptr ? *rt_read : *rt_first,
					cmd,
					getEyeAdaptionRate(),
					getEyeAdaptionKey()
				);
			}
			if (getBloomEnabled())
			{
				wi::renderer::ComputeBloom(
					bloomResources,
					rt_first == nullptr ? *rt_read : *rt_first,
					cmd,
					getBloomThreshold(),
					getExposure(),
					getEyeAdaptionEnabled() ? &luminanceResources.luminance : nullptr
				);
			}

			wi::renderer::Postprocess_Tonemap(
				rt_first == nullptr ? *rt_read : *rt_first,
				*rt_write,
				cmd,
				getExposure(),
				getBrightness(),
				getContrast(),
				getSaturation(),
				getDitherEnabled(),
				getColorGradingEnabled() ? (scene->weather.colorGradingMap.IsValid() ? &scene->weather.colorGradingMap.GetTexture() : nullptr) : nullptr,
				&rtParticleDistortion,
				getEyeAdaptionEnabled() ? &luminanceResources.luminance : nullptr,
				getBloomEnabled() ? &bloomResources.texture_bloom : nullptr,
				colorspace,
				getTonemap(),
				&distortion_overlay,
				getHDRCalibration()
			);

			rt_first = nullptr;
			std::swap(rt_read, rt_write);
		}

		// 3.) LDR post process chain
		{
			for (auto& x : custom_post_processes)
			{
				if (x.stage == CustomPostprocess::Stage::AfterTonemap)
				{
					wi::renderer::Postprocess_Custom(
						x.computeshader,
						*rt_read,
						*rt_write,
						cmd,
						x.params0,
						x.params1,
						x.name.c_str()
					);

					std::swap(rt_read, rt_write);
				}
			}

			if (getSharpenFilterEnabled())
			{
				wi::renderer::Postprocess_Sharpen(*rt_read, *rt_write, cmd, getSharpenFilterAmount());

				std::swap(rt_read, rt_write);
			}

			if (getFXAAEnabled())
			{
				wi::renderer::Postprocess_FXAA(*rt_read, *rt_write, cmd);

				std::swap(rt_read, rt_write);
			}

			if (getChromaticAberrationEnabled())
			{
				wi::renderer::Postprocess_Chromatic_Aberration(*rt_read, *rt_write, cmd, getChromaticAberrationAmount());

				std::swap(rt_read, rt_write);
			}

			if (getCRTFilterEnabled())
			{
				wi::renderer::Postprocess_CRT(*rt_read, *rt_write, cmd, 0, 0, true);

				std::swap(rt_read, rt_write);
			}

			lastPostprocessRT = rt_read;

			// GUI Background blurring:
			{
				auto range = wi::profiler::BeginRangeGPU("GUI Background Blur", cmd);
				device->EventBegin("GUI Background Blur", cmd);
				bool hdrToSRGB = colorspace != ColorSpace::SRGB;
				wi::renderer::Postprocess_Downsample4x(*rt_read, rtGUIBlurredBackground[0], cmd, hdrToSRGB);
				wi::renderer::Postprocess_Downsample4x(rtGUIBlurredBackground[0], rtGUIBlurredBackground[2], cmd);
				wi::renderer::Postprocess_Blur_Gaussian(rtGUIBlurredBackground[2], rtGUIBlurredBackground[1], rtGUIBlurredBackground[2], cmd, -1, -1, true);
				device->EventEnd(cmd);
				wi::profiler::EndRange(range);
			}

			if (rtFSR[0].IsValid() && getFSREnabled())
			{
				wi::renderer::Postprocess_FSR(*rt_read, rtFSR[1], rtFSR[0], cmd, getFSRSharpness());
				lastPostprocessRT = &rtFSR[0];
			}
		}
	}

	void RenderPath3D::RenderCameraComponents(wi::jobsystem::context& ctx) const
	{
		// Render-to-texture camera components:
		for (uint32_t i = 0; i < scene->cameras.GetCount() && getSceneUpdateEnabled(); ++i)
		{
			wi::scene::CameraComponent& camera = scene->cameras[i];
			if (camera.render_to_texture.resolution.x == 0 || camera.render_to_texture.resolution.y == 0)
			{
				camera.render_to_texture = {};
				continue;
			}

			camera.render_to_texture.time_accumulator += scene->dt;
			bool should_render = (camera.render_to_texture.update_interval <= 0.0f) || 
				(camera.render_to_texture.time_accumulator >= camera.render_to_texture.update_interval);
			if (!should_render)
			{
				continue;
			}
			camera.render_to_texture.time_accumulator = 0.0f;

			GraphicsDevice* device = GetDevice();
			CommandList cmd = device->BeginCommandList();

			if (!camera.render_to_texture.rendertarget_render.IsValid() ||
				camera.render_to_texture.rendertarget_render.desc.width != camera.render_to_texture.resolution.x ||
				camera.render_to_texture.rendertarget_render.desc.height != camera.render_to_texture.resolution.y ||
				camera.render_to_texture.rendertarget_MSAA.desc.sample_count != camera.render_to_texture.sample_count
				)
			{
				TextureDesc desc;
				desc.width = camera.render_to_texture.resolution.x;
				desc.height = camera.render_to_texture.resolution.y;
				desc.format = wi::renderer::format_rendertarget_main;
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
				desc.mip_levels = GetMipCount(desc.width, desc.height);
				bool success = device->CreateTexture(&desc, nullptr, &camera.render_to_texture.rendertarget_render);
				assert(success);
				device->SetName(&camera.render_to_texture.rendertarget_render, "CameraComponent::rendertarget_render");
				success = device->CreateTexture(&desc, nullptr, &camera.render_to_texture.rendertarget_display);
				assert(success);
				device->SetName(&camera.render_to_texture.rendertarget_display, "CameraComponent::rendertarget_display");

				for (uint32_t i = 0; i < camera.render_to_texture.rendertarget_render.desc.mip_levels; ++i)
				{
					int subresource_index;
					subresource_index = device->CreateSubresource(&camera.render_to_texture.rendertarget_render, SubresourceType::SRV, 0, 1, i, 1);
					assert(subresource_index == i);
					subresource_index = device->CreateSubresource(&camera.render_to_texture.rendertarget_display, SubresourceType::SRV, 0, 1, i, 1);
					assert(subresource_index == i);
					subresource_index = device->CreateSubresource(&camera.render_to_texture.rendertarget_render, SubresourceType::UAV, 0, 1, i, 1);
					assert(subresource_index == i);
					subresource_index = device->CreateSubresource(&camera.render_to_texture.rendertarget_display, SubresourceType::UAV, 0, 1, i, 1);
					assert(subresource_index == i);
				}

				desc.mip_levels = 1;
				if (camera.render_to_texture.sample_count > 1)
				{
					device->CreateSubresource(&camera.render_to_texture.rendertarget_render, SubresourceType::RTV, 0, 1, 0, 1); // resolve, swapped
					device->CreateSubresource(&camera.render_to_texture.rendertarget_display, SubresourceType::RTV, 0, 1, 0, 1); // resolve, swapped
					desc.sample_count = camera.render_to_texture.sample_count;
					desc.layout = ResourceState::RENDERTARGET;
					desc.bind_flags = BindFlag::RENDER_TARGET;
					success = device->CreateTexture(&desc, nullptr, &camera.render_to_texture.rendertarget_MSAA);
					assert(success);
					device->SetName(&camera.render_to_texture.rendertarget_MSAA, "CameraComponent::rendertarget_MSAA");
				}
				else
				{
					camera.render_to_texture.rendertarget_MSAA = {};
				}

				desc.format = wi::renderer::format_depthbuffer_main;
				desc.bind_flags = BindFlag::DEPTH_STENCIL | BindFlag::SHADER_RESOURCE;
				desc.layout = ResourceState::SHADER_RESOURCE;
				success = device->CreateTexture(&desc, nullptr, &camera.render_to_texture.depthstencil);
				assert(success);
				device->SetName(&camera.render_to_texture.depthstencil, "CameraComponent::depthstencil");

				if (camera.render_to_texture.sample_count > 1)
				{
					desc.sample_count = 1;
					desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
					desc.layout = ResourceState::SHADER_RESOURCE;
					desc.format = Format::R32_FLOAT;
					success = device->CreateTexture(&desc, nullptr, &camera.render_to_texture.depthstencil_resolved);
					assert(success);
					device->SetName(&camera.render_to_texture.depthstencil_resolved, "CameraComponent::depthstencil_resolved");
				}
				else
				{
					camera.render_to_texture.depthstencil_resolved = {};
				}

				wi::renderer::TiledLightResources tiledres;
				wi::renderer::CreateTiledLightResources(tiledres, camera.render_to_texture.resolution);
				camera.render_to_texture.tileCount = tiledres.tileCount;
				camera.render_to_texture.entityTiles = tiledres.entityTiles;

				camera.render_to_texture.visibility = wi::allocator::make_shared<wi::renderer::Visibility>();
			}
			if (getSceneUpdateEnabled())
			{
				std::swap(camera.render_to_texture.rendertarget_render, camera.render_to_texture.rendertarget_display);
			}
			camera.width = (float)camera.render_to_texture.resolution.x;
			camera.height = (float)camera.render_to_texture.resolution.y;
			camera.sample_count = camera.render_to_texture.sample_count;
			camera.UpdateCamera();

			if (camera.render_to_texture.depthstencil_resolved.IsValid())
			{
				camera.texture_depth_index = device->GetDescriptorIndex(&camera.render_to_texture.depthstencil_resolved, SubresourceType::SRV);
			}
			else
			{
				camera.texture_depth_index = device->GetDescriptorIndex(&camera.render_to_texture.depthstencil, SubresourceType::SRV);
			}
			camera.buffer_entitytiles_index = device->GetDescriptorIndex(&camera.render_to_texture.entityTiles, SubresourceType::SRV);


			wi::jobsystem::Execute(ctx, [this, cmd, i](wi::jobsystem::JobArgs args) {
				GraphicsDevice* device = GetDevice();
				wi::scene::CameraComponent& camera = scene->cameras[i]; // reload, not captured in lambda (alloc)
				wi::renderer::Visibility& visibility = *(wi::renderer::Visibility*)camera.render_to_texture.visibility.get();
				visibility.layerMask = getLayerMask();
				visibility.scene = scene;
				visibility.camera = &camera;
				visibility.flags = wi::renderer::Visibility::ALLOW_OBJECTS;
				visibility.flags |= wi::renderer::Visibility::ALLOW_HAIRS;
				visibility.flags |= wi::renderer::Visibility::ALLOW_LIGHTS;
				visibility.flags |= wi::renderer::Visibility::ALLOW_DECALS;
				visibility.flags |= wi::renderer::Visibility::ALLOW_ENVPROBES;
				wi::renderer::UpdateVisibility(visibility);

				ScopedGPUProfiling("Camera Entity", cmd);
				device->EventBegin("Camera Entity", cmd);
				wi::renderer::BindCommonResources(cmd);
				wi::renderer::BindCameraCB(
					camera,
					camera,
					camera,
					cmd
				);
				wi::graphics::Rect scissor;
				scissor.right = (int32_t)camera.render_to_texture.depthstencil.desc.width;
				scissor.bottom = (int32_t)camera.render_to_texture.depthstencil.desc.height;
				device->BindScissorRects(1, &scissor, cmd);
				Viewport vp;
				vp.width = (float)camera.render_to_texture.depthstencil.desc.width;
				vp.height = (float)camera.render_to_texture.depthstencil.desc.height;
				device->BindViewports(1, &vp, cmd);
				// prepass:
				{
					RenderPassImage rp[] = {
						RenderPassImage::DepthStencil(&camera.render_to_texture.depthstencil, RenderPassImage::LoadOp::CLEAR, RenderPassImage::StoreOp::STORE, camera.render_to_texture.depthstencil.desc.layout, ResourceState::DEPTHSTENCIL, ResourceState::SHADER_RESOURCE),
					};
					device->RenderPassBegin(rp, arraysize(rp), cmd);
					wi::renderer::DrawScene(
						visibility,
						RENDERPASS_PREPASS_DEPTHONLY,
						cmd,
						wi::renderer::DRAWSCENE_OPAQUE |
						wi::renderer::DRAWSCENE_IMPOSTOR |
						wi::renderer::DRAWSCENE_HAIRPARTICLE
					);
					device->RenderPassEnd(cmd);
				}
				if (camera.render_to_texture.depthstencil_resolved.IsValid())
				{
					wi::renderer::ResolveMSAADepthBuffer(camera.render_to_texture.depthstencil_resolved, camera.render_to_texture.depthstencil, cmd);
				}
				wi::renderer::TiledLightResources tiledres;
				tiledres.tileCount = camera.render_to_texture.tileCount;
				tiledres.entityTiles = camera.render_to_texture.entityTiles;
				wi::renderer::ComputeTiledLightCulling(tiledres, visibility, {}, cmd);
				// color pass:
				{
					RenderPassImage rp[3];
					uint32_t rp_count = 0;
					if (camera.render_to_texture.rendertarget_MSAA.IsValid())
					{
						rp[rp_count++] = RenderPassImage::RenderTarget(&camera.render_to_texture.rendertarget_MSAA, RenderPassImage::LoadOp::CLEAR, RenderPassImage::StoreOp::DONTCARE, ResourceState::RENDERTARGET, ResourceState::RENDERTARGET);
						rp[rp_count++] = RenderPassImage::Resolve(&camera.render_to_texture.rendertarget_render, ResourceState::SHADER_RESOURCE, ResourceState::SHADER_RESOURCE, 0);
					}
					else
					{
						rp[rp_count++] = RenderPassImage::RenderTarget(&camera.render_to_texture.rendertarget_render, RenderPassImage::LoadOp::CLEAR);
					}
					rp[rp_count++] = RenderPassImage::DepthStencil(&camera.render_to_texture.depthstencil, RenderPassImage::LoadOp::LOAD, RenderPassImage::StoreOp::DONTCARE, ResourceState::SHADER_RESOURCE, ResourceState::DEPTHSTENCIL, camera.render_to_texture.depthstencil.desc.layout);
					device->RenderPassBegin(rp, rp_count, cmd);
					wi::renderer::DrawScene(
						visibility,
						RENDERPASS_MAIN,
						cmd,
						wi::renderer::DRAWSCENE_OPAQUE |
						wi::renderer::DRAWSCENE_IMPOSTOR |
						wi::renderer::DRAWSCENE_HAIRPARTICLE
					);
					wi::renderer::DrawScene(
						visibility,
						RENDERPASS_MAIN,
						cmd,
						wi::renderer::DRAWSCENE_TRANSPARENT
					);
					wi::renderer::DrawSky(*scene, cmd);
					wi::renderer::DrawLightVisualizers(visibility, cmd);
					device->RenderPassEnd(cmd);

					if (camera.IsCRT() && getSceneUpdateEnabled())
					{
						wi::renderer::Postprocess_CRT(camera.render_to_texture.rendertarget_render, camera.render_to_texture.rendertarget_display, cmd, 0, 0, false);
						// Swap so rendertarget_render now contains the CRT-processed result for mipchain and display
						std::swap(camera.render_to_texture.rendertarget_render, camera.render_to_texture.rendertarget_display);
					}

					wi::renderer::GenerateMipChain(camera.render_to_texture.rendertarget_render, wi::renderer::MIPGENFILTER_LINEAR, cmd);
				}
				device->EventEnd(cmd);
			});
		}
	}

	void RenderPath3D::setAO(AO value)
	{
		ao = value;

		if (!rtParticleDistortion.IsValid())
			return; // ResizeBuffers hasn't been called yet

		rtAO = {};
		ssaoResources = {};
		msaoResources = {};
		rtaoResources = {};

		if (ao == AO_DISABLED)
		{
			return;
		}

		XMUINT2 internalResolution = GetInternalResolution();
		if (internalResolution.x == 0 || internalResolution.y == 0)
			return;

		TextureDesc desc;
		desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS | BindFlag::RENDER_TARGET; // render target binding for aliasing (in case resource heap tier < 2)
		desc.format = Format::R8_UNORM;
		desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;

		switch (ao)
		{
		case RenderPath3D::AO_SSAO:
		case RenderPath3D::AO_HBAO:
			desc.width = internalResolution.x / 2;
			desc.height = internalResolution.y / 2;
			break;
		case RenderPath3D::AO_MSAO:
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			break;
		case RenderPath3D::AO_RTAO:
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			break;
		default:
			break;
		}

		if (ComputeTextureMemorySizeInBytes(desc) > ComputeTextureMemorySizeInBytes(rtParticleDistortion.desc))
		{
			// There would be resource aliasing error if we proceed like this!
			//	looks like ResizeBuffers() hasn't been called yet for the current internal resolution
			//	if this happens, then ResizeBuffers() will be called next frame probably and then AO resources
			//	will be created successdully
			return;
		}

		switch (ao)
		{
		case RenderPath3D::AO_SSAO:
		case RenderPath3D::AO_HBAO:
			wi::renderer::CreateSSAOResources(ssaoResources, internalResolution);
			break;
		case RenderPath3D::AO_MSAO:
			wi::renderer::CreateMSAOResources(msaoResources, internalResolution);
			break;
		case RenderPath3D::AO_RTAO:
			wi::renderer::CreateRTAOResources(rtaoResources, internalResolution);
			break;
		default:
			break;
		}

		GraphicsDevice* device = wi::graphics::GetDevice();
		device->CreateTexture(&desc, nullptr, &rtAO, &aliasingAllocation, offset_rtAO); // aliasing!
		device->SetName(&rtAO, "renderpath3D.rtAO");
	}
	void RenderPath3D::setSSREnabled(bool value)
	{
		ssrEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R16G16B16A16_FLOAT;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
			device->CreateTexture(&desc, nullptr, &rtSSR);
			device->SetName(&rtSSR, "renderpath3D.rtSSR");

			wi::renderer::CreateSSRResources(ssrResources, internalResolution, ssrQuality);
		}
		else
		{
			ssrResources = {};
		}
	}
	void RenderPath3D::setSSGIEnabled(bool value)
	{
		ssgiEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R16G16B16A16_FLOAT;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.layout = ResourceState::SHADER_RESOURCE_COMPUTE;
			device->CreateTexture(&desc, nullptr, &rtSSGI);
			device->SetName(&rtSSGI, "renderpath3D.rtSSGI");

			wi::renderer::CreateSSGIResources(ssgiResources, internalResolution);
		}
		else
		{
			ssgiResources = {};
		}
	}
	void RenderPath3D::setRaytracedReflectionsEnabled(bool value)
	{
		raytracedReflectionsEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R16G16B16A16_FLOAT;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			device->CreateTexture(&desc, nullptr, &rtSSR);
			device->SetName(&rtSSR, "renderpath3D.rtSSR");

			wi::renderer::CreateRTReflectionResources(rtreflectionResources, internalResolution, raytracedReflectionsQuality);
		}
		else
		{
			rtreflectionResources = {};
		}
	}
	void RenderPath3D::setRaytracedDiffuseEnabled(bool value)
	{
		raytracedDiffuseEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = Format::R16G16B16A16_FLOAT;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			device->CreateTexture(&desc, nullptr, &rtRaytracedDiffuse);
			device->SetName(&rtRaytracedDiffuse, "renderpath3D.rtRaytracedDiffuse");

			wi::renderer::CreateRTDiffuseResources(rtdiffuseResources, internalResolution, raytracedDiffuseQuality);
		}
		else
		{
			rtRaytracedDiffuse = {};
			rtdiffuseResources = {};
		}
	}
	void RenderPath3D::setFSREnabled(bool value)
	{
		fsrEnabled = value;

		if (resolutionScale < 1.0f && fsrEnabled)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			if (GetPhysicalWidth() == 0 || GetPhysicalHeight() == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = wi::renderer::format_rendertarget_main;
			desc.width = GetPhysicalWidth();
			desc.height = GetPhysicalHeight();
			device->CreateTexture(&desc, nullptr, &rtFSR[0]);
			device->SetName(&rtFSR[0], "renderpath3D.rtFSR[0]");
			device->CreateTexture(&desc, nullptr, &rtFSR[1]);
			device->SetName(&rtFSR[1], "renderpath3D.rtFSR[1]");
		}
		else
		{
			if (!getFSR2Enabled())
			{
				// These are used both for FSR and FSR2
				rtFSR[0] = {};
				rtFSR[1] = {};
			}
		}
	}
	void RenderPath3D::setFSR2Enabled(bool value)
	{
		fsr2Enabled = value;

		if (fsr2Enabled)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			if (GetPhysicalWidth() == 0 || GetPhysicalHeight() == 0)
				return;

			XMUINT2 displayResolution = XMUINT2(
				std::max(GetPhysicalWidth(), GetInternalResolution().x),
				std::max(GetPhysicalHeight(), GetInternalResolution().y)
			);

			wi::renderer::CreateFSR2Resources(fsr2Resources, GetInternalResolution(), displayResolution);

			TextureDesc desc;
			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.format = wi::renderer::format_rendertarget_main;
			desc.width = displayResolution.x;
			desc.height = displayResolution.y;
			device->CreateTexture(&desc, nullptr, &rtFSR[0]);
			device->SetName(&rtFSR[0], "renderpath3D.rtFSR[0]");
			device->CreateTexture(&desc, nullptr, &rtFSR[1]);
			device->SetName(&rtFSR[1], "renderpath3D.rtFSR[1]");
		}
		else
		{
			fsr2Resources = {};
			if (!getFSREnabled())
			{
				// These are used both for FSR and FSR2
				rtFSR[0] = {};
				rtFSR[1] = {};
			}
		}

		// Depending on FSR2 is on/off, these either need to run at display or internal resolution:
		motionblurResources = {};
		depthoffieldResources = {};
	}
	void RenderPath3D::setFSR2Preset(FSR2_Preset preset)
	{
		wi::graphics::SamplerDesc desc = wi::renderer::GetSampler(wi::enums::SAMPLER_OBJECTSHADER)->GetDesc();
		switch (preset)
		{
		default:
		case FSR2_Preset::Quality:
			resolutionScale = 1.0f / 1.5f;
			desc.mip_lod_bias = -1.58f;
			break;
		case FSR2_Preset::Balanced:
			resolutionScale = 1.0f / 1.7f;
			desc.mip_lod_bias = -1.76f;
			break;
		case FSR2_Preset::Performance:
			resolutionScale = 1.0f / 2.0f;
			desc.mip_lod_bias = -2.0f;
			break;
		case FSR2_Preset::Ultra_Performance:
			resolutionScale = 1.0f / 3.0f;
			desc.mip_lod_bias = -2.58f;
			break;
		}
		wi::renderer::ModifyObjectSampler(desc);
	}
	void RenderPath3D::setMotionBlurEnabled(bool value)
	{
		motionBlurEnabled = value;
	}
	void RenderPath3D::setDepthOfFieldEnabled(bool value)
	{
		depthOfFieldEnabled = value;
	}
	void RenderPath3D::setEyeAdaptionEnabled(bool value)
	{
		eyeAdaptionEnabled = value;

		if (value)
		{
			wi::renderer::CreateLuminanceResources(luminanceResources, GetInternalResolution());
		}
		else
		{
			luminanceResources = {};
		}
	}
	void RenderPath3D::setReflectionsEnabled(bool value)
	{
		reflectionsEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			if (IsStereoSecondary())
			{
				CreateStereoReflectionSlices(); // of the arrays of the primary
				return;
			}
			const bool stereo = IsStereoPrimary();

			TextureDesc desc;
			desc.array_size = stereo ? 2 : 1;
			desc.format = wi::renderer::format_rendertarget_main;
			desc.width = uint32_t((float)internalResolution.x * planarReflectionResolutionScale);
			desc.height = uint32_t((float)internalResolution.y * planarReflectionResolutionScale);
			desc.sample_count = planarReflectionMSAASampleCount;
			if (desc.sample_count > 1)
			{
				desc.bind_flags = BindFlag::RENDER_TARGET;
				desc.misc_flags = ResourceMiscFlag::TRANSIENT_ATTACHMENT;
				desc.layout = ResourceState::RENDERTARGET;
			}
			else
			{
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			}
			device->CreateTexture(&desc, nullptr, stereo ? &stereo_rtReflection_render : &rtReflection_render);
			device->SetName(stereo ? &stereo_rtReflection_render : &rtReflection_render, "renderpath3D.rtReflection_render");

			desc.misc_flags = ResourceMiscFlag::NONE;
			desc.bind_flags = BindFlag::DEPTH_STENCIL | BindFlag::SHADER_RESOURCE;
			desc.format = wi::renderer::format_depthbuffer_main;
			desc.layout = ResourceState::SHADER_RESOURCE;
			device->CreateTexture(&desc, nullptr, stereo ? &stereo_depthBuffer_Reflection_render : &depthBuffer_Reflection_render);
			device->SetName(stereo ? &stereo_depthBuffer_Reflection_render : &depthBuffer_Reflection_render, "renderpath3D.depthBuffer_Reflection_render");

			if (stereo)
			{
				if (desc.sample_count > 1)
				{
					desc.sample_count = 1;
					desc.format = wi::renderer::format_rendertarget_main;
					desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
					device->CreateTexture(&desc, nullptr, &stereo_rtReflection);
					device->SetName(&stereo_rtReflection, "renderpath3D.stereo_rtReflection");
				}
				else
				{
					stereo_rtReflection = stereo_rtReflection_render;
				}
				ForEachStereoEye([](const RenderPath3D& eye) {
					const_cast<RenderPath3D&>(eye).CreateStereoReflectionSlices();
				});
				return;
			}

			if (desc.sample_count > 1)
			{
				desc.sample_count = 1;
				desc.format = wi::renderer::format_rendertarget_main;
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
				device->CreateTexture(&desc, nullptr, &rtReflection);
				device->SetName(&rtReflection, "renderpath3D.rtReflection");

				desc.format = Format::R16_UNORM;
				desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADER_RESOURCE;
				device->CreateTexture(&desc, nullptr, &depthBuffer_Reflection);
				device->SetName(&depthBuffer_Reflection, "renderpath3D.depthBuffer_Reflection");
			}
			else
			{
				rtReflection = rtReflection_render;
				depthBuffer_Reflection = depthBuffer_Reflection_render;
			}

			wi::renderer::CreateTiledLightResources(tiledLightResources_planarReflection, XMUINT2(depthBuffer_Reflection.desc.width, depthBuffer_Reflection.desc.height));
		}
		else
		{
			rtReflection_render = {};
			rtReflection = {};
			depthBuffer_Reflection_render = {};
			depthBuffer_Reflection = {};
			tiledLightResources_planarReflection = {};
			stereo_rtReflection_render = {};
			stereo_rtReflection = {};
			stereo_depthBuffer_Reflection_render = {};
		}
	}
	void RenderPath3D::CreateStereoReflectionSlices()
	{
		const RenderPath3D& owner = IsStereoSecondary() ? *stereo_primary : *this;
		if (!owner.stereo_rtReflection.IsValid())
			return; // the primary comes later and makes them
		GraphicsDevice* device = wi::graphics::GetDevice();
		const uint32_t slice = IsStereoSecondary() ? 1 : 0;
		device->CreateTextureSlice(&owner.stereo_rtReflection, slice, &rtReflection);
		device->CreateTextureSlice(&owner.stereo_depthBuffer_Reflection_render, slice, &depthBuffer_Reflection_render);
		if (owner.stereo_depthBuffer_Reflection_render.desc.sample_count > 1)
		{
			TextureDesc desc;
			desc.width = owner.stereo_rtReflection.desc.width;
			desc.height = owner.stereo_rtReflection.desc.height;
			desc.format = Format::R16_UNORM;
			desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADER_RESOURCE;
			device->CreateTexture(&desc, nullptr, &depthBuffer_Reflection);
			device->SetName(&depthBuffer_Reflection, "renderpath3D.depthBuffer_Reflection");
		}
		else
		{
			depthBuffer_Reflection = depthBuffer_Reflection_render;
		}
		wi::renderer::CreateTiledLightResources(tiledLightResources_planarReflection, XMUINT2(depthBuffer_Reflection.desc.width, depthBuffer_Reflection.desc.height));
	}
	uint64_t RenderPath3D::ReadReflectorSamples()
	{
		GraphicsDevice* device = wi::graphics::GetDevice();
		if (!reflector_queries.IsValid())
		{
			GPUQueryHeapDesc desc;
			desc.type = GpuQueryType::OCCLUSION;
			desc.query_count = arraysize(reflector_samples);
			device->CreateQueryHeap(&desc, &reflector_queries);
			GPUBufferDesc buffer;
			buffer.usage = Usage::READBACK;
			buffer.size = sizeof(uint64_t);
			for (GPUBuffer& result : reflector_samples)
			{
				device->CreateBuffer(&buffer, nullptr, &result);
				device->SetName(&result, "renderpath3D.reflector_samples");
			}
		}
		// The oldest result, this frame writes the next one there:
		const uint32_t index = device->GetBufferIndex();
		const bool counted = reflector_counted[index];
		reflector_counted[index] = false;
		return counted && reflector_samples[index].mapped_data != nullptr ? *(const uint64_t*)reflector_samples[index].mapped_data : 0;
	}
	bool RenderPath3D::IsPrimitiveIDRequired() const
	{
		return
			visibility_shading_in_compute ||
			visibilityResources.IsValid() ||
			rtVelocity.IsValid() ||
			reprojectedDepth.IsValid() ||
			meshblendResources.IsValid() ||
			(getMeshBlendEnabled() && visibility_main.IsMeshBlendVisible()) ||
			getAO() == AO_RTAO ||
			wi::renderer::GetSurfelGIEnabled() ||
			wi::renderer::GetDebugMeshlets()
			;
	}
	void RenderPath3D::setPlanarReflectionQuality(float resolutionScale, uint32_t msaaSampleCount)
	{
		planarReflectionResolutionScale = resolutionScale;
		planarReflectionMSAASampleCount = msaaSampleCount;
		setReflectionsEnabled(getReflectionsEnabled());
	}
	void RenderPath3D::setBloomEnabled(bool value)
	{
		bloomEnabled = value;

		if (value)
		{
			const XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;
			wi::renderer::CreateBloomResources(bloomResources, internalResolution);
		}
		else
		{
			bloomResources = {};
		}
	}
	void RenderPath3D::setVolumeLightsEnabled(bool value)
	{
		volumeLightsEnabled = value;

		if (value)
		{
			const GraphicsDevice* device = wi::graphics::GetDevice();
			const XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.format = Format::R16G16B16A16_FLOAT;
			desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.width = internalResolution.x / 2;
			desc.height = internalResolution.y / 2;
			device->CreateTexture(&desc, nullptr, &rtVolumetricLights);
			device->SetName(&rtVolumetricLights, "renderpath3D.rtVolumetricLights");
		}
		else
		{
			rtVolumetricLights = {};
		}
	}
	void RenderPath3D::setLightShaftsEnabled(bool value)
	{
		lightShaftsEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			desc.format = wi::renderer::format_rendertarget_main;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			desc.sample_count = getMSAASampleCount();
			device->CreateTexture(&desc, nullptr, &rtSun[0]);
			device->SetName(&rtSun[0], "renderpath3D.rtSun[0]");

			desc.bind_flags = BindFlag::SHADER_RESOURCE | BindFlag::UNORDERED_ACCESS;
			desc.sample_count = 1;
			desc.width = internalResolution.x / 4;
			desc.height = internalResolution.y / 4;
			device->CreateTexture(&desc, nullptr, &rtSun[1]);
			device->SetName(&rtSun[1], "renderpath3D.rtSun[1]");
			device->CreateTexture(&desc, nullptr, &rtSun[2]);
			device->SetName(&rtSun[2], "renderpath3D.rtSun[2]");

			if (getMSAASampleCount() > 1)
			{
				desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
				desc.width = internalResolution.x;
				desc.height = internalResolution.y;
				desc.sample_count = 1;
				device->CreateTexture(&desc, nullptr, &rtSun_resolved);
				device->SetName(&rtSun_resolved, "renderpath3D.rtSun_resolved");
			}
		}
		else
		{
			rtSun[0] = {};
			rtSun[1] = {};
			rtSun[2] = {};
			rtSun_resolved = {};
		}
	}
	void RenderPath3D::setOutlineEnabled(bool value)
	{
		outlineEnabled = value;

		if (value)
		{
			GraphicsDevice* device = wi::graphics::GetDevice();
			XMUINT2 internalResolution = GetInternalResolution();
			if (internalResolution.x == 0 || internalResolution.y == 0)
				return;

			TextureDesc desc;
			desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
			desc.format = Format::R32_FLOAT;
			desc.width = internalResolution.x;
			desc.height = internalResolution.y;
			device->CreateTexture(&desc, nullptr, &rtOutlineSource);
			device->SetName(&rtOutlineSource, "renderpath3D.rtOutlineSource");

			if (getMSAASampleCount() > 1)
			{
				desc.bind_flags = BindFlag::RENDER_TARGET;
				desc.sample_count = getMSAASampleCount();
				desc.misc_flags = ResourceMiscFlag::TRANSIENT_ATTACHMENT;
				desc.layout = ResourceState::RENDERTARGET;
				device->CreateTexture(&desc, nullptr, &rtOutlineSource_MSAA);
				device->SetName(&rtOutlineSource_MSAA, "renderpath3D.rtOutlineSource_MSAA");
			}
		}
		else
		{
			rtOutlineSource = {};
			rtOutlineSource_MSAA = {};
		}
	}

	Texture RenderPath3D::CreateScreenshotWithAlphaBackground(uint8_t stencilref, wi::image::STENCILMODE stencilmode, wi::image::STENCILREFMODE stencilrefmode)
	{
		TextureDesc desc = rtMain_render.GetDesc();
		desc.format = Format::R8G8B8A8_UNORM;
		desc.bind_flags = BindFlag::RENDER_TARGET | BindFlag::SHADER_RESOURCE;
		Texture tex;
		GraphicsDevice* device = GetDevice();
		bool success = device->CreateTexture(&desc, nullptr, &tex);
		assert(success);

		Texture tex_resolved;
		if (desc.sample_count > 1)
		{
			desc.sample_count = 1;
			success = device->CreateTexture(&desc, nullptr, &tex_resolved);
			assert(success);
		}

		CommandList cmd = device->BeginCommandList();
		RenderPassImage rp[] = {
			RenderPassImage::RenderTarget(&tex, RenderPassImage::LoadOp::CLEAR),
			RenderPassImage::DepthStencil(GetDepthStencil()),
			RenderPassImage::Resolve(&tex_resolved),
		};
		device->RenderPassBegin(rp, tex_resolved.IsValid() ? 3 : 2, cmd);
		Viewport vp;
		vp.width = (float)desc.width;
		vp.height = (float)desc.height;
		device->BindViewports(1, &vp, cmd);
		wi::image::Params fx;
		fx.stencilComp = stencilmode;
		fx.stencilRef = stencilref;
		fx.stencilRefMode = stencilrefmode;
		fx.enableFullScreen();
		wi::image::Draw(GetLastPostprocessRT(), fx, cmd);
		device->RenderPassEnd(cmd);

		if (tex_resolved.IsValid())
			return tex_resolved;
		return tex;
	}

	void RenderPath3D::RenderEye_ComputeEffects(CommandList cmd) const
	{

		GraphicsDevice* device = wi::graphics::GetDevice();

		wi::renderer::BindCameraCB(
			*camera,
			camera_previous,
			camera_reflection,
			cmd
		);

		if (primitiveID_required)
		{
			wi::renderer::Visibility_Prepare(
				visibilityResources,
				rtPrimitiveID_render,
				cmd
			);
		}

		wi::renderer::ComputeTiledLightCulling(
			tiledLightResources,
			visibility_main,
			debugUAV,
			cmd
		);

		if (
			getSSREnabled() ||
			getSSGIEnabled() ||
			getRaytracedReflectionEnabled() ||
			getRaytracedDiffuseEnabled() ||
			wi::renderer::GetScreenSpaceShadowsEnabled() ||
			wi::renderer::GetRaytracedShadowsEnabled() ||
			wi::renderer::GetVXGIEnabled()
			)
		{
			// These post effects require surface normals and/or roughness
			wi::renderer::Visibility_Surface(
				visibilityResources,
				cmd
			);
		}

		if (rtVelocity.IsValid())
		{
			wi::renderer::Visibility_Velocity(
				visibilityResources,
				rtVelocity,
				cmd
			);
		}

		if (wi::renderer::GetSurfelGIEnabled())
		{
			wi::renderer::SurfelGI_Coverage(
				surfelGIResources,
				*scene,
				depthBuffer_Copy,
				debugUAV,
				cmd
			);
		}

		RenderAO(cmd);

		if (wi::renderer::GetVariableRateShadingClassification() && device->CheckCapability(GraphicsDeviceCapability::VARIABLE_RATE_SHADING_TIER2))
		{
			wi::renderer::ComputeShadingRateClassification(
				rtShadingRate,
				debugUAV,
				cmd
			);
		}

		RenderSSR(cmd);

		RenderSSGI(cmd);

		if (wi::renderer::GetWireframeMode() == wi::renderer::WIREFRAME_DISABLED)
		{
			if (wi::renderer::GetRaytracedShadowsEnabled())
			{
				wi::renderer::Postprocess_RTShadow(
					rtshadowResources,
					*scene,
					rtShadow,
					cmd
				);
			}
			else if (wi::renderer::GetScreenSpaceShadowsEnabled()) // rtshadow or screenspace shadow, not both
			{
				wi::renderer::Postprocess_ScreenSpaceShadow(
					screenspaceshadowResources,
					rtShadow,
					cmd,
					getScreenSpaceShadowRange(),
					getScreenSpaceShadowSampleCount()
				);
			}
		}

		if (getMeshBlendEnabled() && visibility_main.IsMeshBlendVisible())
		{
			wi::renderer::PostProcess_MeshBlend_EdgeProcess(meshblendResources, cmd);
		}

	}
	void RenderPath3D::RenderEye_WeatherEffects(CommandList cmd) const
	{

			wi::renderer::BindCameraCB(
				*camera,
				camera_previous,
				camera_reflection,
				cmd
			);

			if (scene->weather.IsVolumetricClouds())
			{
				wi::renderer::Postprocess_VolumetricClouds(
					volumetriccloudResources,
					cmd,
					*camera,
					camera_previous,
					camera_reflection,
					(wi::renderer::GetTemporalAAEnabled() && wi::renderer::GetWireframeMode() == wi::renderer::WIREFRAME_DISABLED) || getFSR2Enabled(),
					scene->weather.volumetricCloudsWeatherMapFirst.IsValid() ? &scene->weather.volumetricCloudsWeatherMapFirst.GetTexture() : nullptr,
					scene->weather.volumetricCloudsWeatherMapSecond.IsValid() ? &scene->weather.volumetricCloudsWeatherMapSecond.GetTexture() : nullptr
				);
			}
			if (scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective())
			{
				wi::renderer::Postprocess_AerialPerspective(
					aerialperspectiveResources,
					cmd
				);
			}
	}
	void RenderPath3D::RenderEye_OpaqueResolve(CommandList cmd) const
	{
			GraphicsDevice* device = wi::graphics::GetDevice();
			device->EventBegin("Opaque Scene (weather blend / MSAA resolve)", cmd);

			wi::renderer::BindCameraCB(
				*camera,
				camera_previous,
				camera_reflection,
				cmd
			);

			Viewport vp;
			vp.width = (float)depthBuffer_Main.GetDesc().width;
			vp.height = (float)depthBuffer_Main.GetDesc().height;
			device->BindViewports(1, &vp, cmd);

			RenderPassImage rp[4] = {};
			uint32_t rp_count = 0;
			rp[rp_count++] = RenderPassImage::RenderTarget(&rtMain_render, RenderPassImage::LoadOp::LOAD);
			if (getMSAASampleCount() > 1)
			{
				rp[rp_count++] = RenderPassImage::Resolve(&rtMain);
			}
			device->RenderPassBegin(rp, rp_count, cmd);

			// Blend Aerial Perspective on top:
			if (scene->weather.IsRealisticSky() && scene->weather.IsRealisticSkyAerialPerspective())
			{
				device->EventBegin("Aerial Perspective Blend", cmd);
				wi::image::Params fx;
				fx.enableFullScreen();
				fx.blendFlag = BLENDMODE_PREMULTIPLIED;
				wi::image::Draw(&aerialperspectiveResources.texture_output, fx, cmd);
				device->EventEnd(cmd);
			}

			// Blend the volumetric clouds on top of opaque scene if they will be refracted by ocean:
			if (scene->weather.IsVolumetricClouds() && !ocean_behind_clouds)
			{
				wi::renderer::Postprocess_VolumetricClouds_Upsample(volumetriccloudResources, cmd);
			}

			device->RenderPassEnd(cmd);

			device->EventEnd(cmd);
	}
	void RenderPath3D::RenderEye_Transparents(CommandList cmd) const
	{

		GraphicsDevice* device = wi::graphics::GetDevice();

		wi::renderer::BindCameraCB(
			*camera,
			camera_previous,
			camera_reflection,
			cmd
		);
		wi::renderer::BindCommonResources(cmd);

		RenderLightShafts(cmd);

		RenderVolumetrics(cmd);

		RenderTransparents(cmd);
	}
	void RenderPath3D::RenderEye_OpaquePrepare(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		wi::renderer::BindCameraCB(
			*camera,
			camera_previous,
			camera_reflection,
			cmd
		);

		if (getRaytracedReflectionEnabled())
		{
			wi::renderer::Postprocess_RTReflection(
				rtreflectionResources,
				*scene,
				rtSSR,
				cmd,
				getRaytracedReflectionsRange(),
				getReflectionRoughnessCutoff()
			);
		}
		if (getRaytracedDiffuseEnabled())
		{
			wi::renderer::Postprocess_RTDiffuse(
				rtdiffuseResources,
				*scene,
				rtRaytracedDiffuse,
				cmd,
				getRaytracedDiffuseRange()
			);
		}
		if (wi::renderer::GetVXGIEnabled())
		{
			wi::renderer::VXGI_Resolve(
				vxgiResources,
				*scene,
				depthBuffer_Copy,
				cmd
			);
		}

		if (visibility_shading_in_compute)
		{
			wi::renderer::Visibility_Shade(
				visibilityResources,
				rtMain,
				cmd
			);
		}

		Viewport vp;
		vp.width = (float)depthBuffer_Main.GetDesc().width;
		vp.height = (float)depthBuffer_Main.GetDesc().height;
		device->BindViewports(1, &vp, cmd);

		wi::graphics::Rect scissor = GetScissorInternalResolution();
		device->BindScissorRects(1, &scissor, cmd);

		if (getOutlineEnabled())
		{
			// Cut off outline source from depth:
			device->EventBegin("Outline Source", cmd);

			if (getMSAASampleCount() > 1)
			{
				RenderPassImage rp[] = {
					RenderPassImage::RenderTarget(&rtOutlineSource_MSAA, RenderPassImage::LoadOp::CLEAR, RenderPassImage::StoreOp::DONTCARE, ResourceState::RENDERTARGET, ResourceState::RENDERTARGET),
					RenderPassImage::DepthStencil(&depthBuffer_Main, RenderPassImage::LoadOp::LOAD),
					RenderPassImage::Resolve(&rtOutlineSource)
				};
				device->RenderPassBegin(rp, arraysize(rp), cmd);
			}
			else
			{
				RenderPassImage rp[] = {
					RenderPassImage::RenderTarget(&rtOutlineSource, RenderPassImage::LoadOp::CLEAR),
					RenderPassImage::DepthStencil(&depthBuffer_Main, RenderPassImage::LoadOp::LOAD)
				};
				device->RenderPassBegin(rp, arraysize(rp), cmd);
			}
			wi::image::Params params;
			params.enableFullScreen();
			params.stencilRefMode = wi::image::STENCILREFMODE_ENGINE;
			params.stencilComp = wi::image::STENCILMODE_EQUAL;
			params.stencilRef = wi::enums::STENCILREF_OUTLINE;
			wi::image::Draw(&depthBuffer_Copy, params, cmd);
			params.stencilRef = wi::enums::STENCILREF_CUSTOMSHADER_OUTLINE;
			wi::image::Draw(&depthBuffer_Copy, params, cmd);
			device->RenderPassEnd(cmd);
			device->EventEnd(cmd);
		}

	}
	void RenderPath3D::RenderEye_OpaqueFinish(CommandList cmd) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();

		if (getMeshBlendEnabled() && visibility_main.IsMeshBlendVisible())
		{
			RenderPassImage rp[4] = {};
			const uint32_t rp_count = GetOpaqueRenderPassImages(rp, false);
			rp[0].loadop = RenderPassImage::LoadOp::LOAD;
			wi::renderer::PostProcess_MeshBlend_Resolve(meshblendResources, rtMain, rp, rp_count, cmd);
		}

		if (rtAO.IsValid())
		{
			device->Barrier(GPUBarrier::Aliasing(&rtAO, &rtParticleDistortion), cmd);
		}

	}
	void RenderPath3D::UpdateFoveation()
	{
		GraphicsDevice* device = wi::graphics::GetDevice();
		if (!foveation.enabled || !IsStereoPrimary() || camera == nullptr || stereo_secondary->camera == nullptr ||
			!device->CheckCapability(GraphicsDeviceCapability::VARIABLE_RATE_SHADING_TIER2))
		{
			stereo_rtShadingRate = {};
			rtFoveation = {};
			if (stereo_secondary != nullptr)
			{
				stereo_secondary->rtFoveation = {};
			}
			return;
		}
		const XMUINT2 resolution = GetInternalResolution();
		const uint32_t tile = std::max(1u, device->GetVariableRateShadingTileSize());
		const uint32_t width = (resolution.x + tile - 1) / tile;
		const uint32_t height = (resolution.y + tile - 1) / tile;

		// Where an eye looks straight ahead, in normalized device coordinates: the projection of a point on the view axis.
		//	Rounded, so that small changes (like jitter) don't make the image again:
		XMFLOAT4 centers;
		float* center = &centers.x;
		for (const wi::scene::CameraComponent* eye : { camera, stereo_secondary->camera })
		{
			const XMFLOAT4X4& P = eye->Projection;
			const float w = P._34 + P._44;
			const float x = std::abs(w) > 1e-6f ? (P._31 + P._41) / w : 0.0f;
			const float y = std::abs(w) > 1e-6f ? (P._32 + P._42) / w : 0.0f;
			*center++ = std::round(x * 50.0f) / 50.0f;
			*center++ = std::round(y * 50.0f) / 50.0f;
		}

		if (stereo_rtShadingRate.IsValid() && stereo_rtShadingRate.desc.width == width && stereo_rtShadingRate.desc.height == height &&
			foveation_built.inner_radius == foveation.inner_radius && foveation_built.outer_radius == foveation.outer_radius &&
			foveation_centers.x == centers.x && foveation_centers.y == centers.y && foveation_centers.z == centers.z && foveation_centers.w == centers.w)
		{
			return;
		}
		foveation_built = foveation;
		foveation_centers = centers;

		uint8_t rates[3] = {};
		device->WriteShadingRateValue(ShadingRate::RATE_1X1, &rates[0]);
		device->WriteShadingRateValue(ShadingRate::RATE_2X2, &rates[1]);
		device->WriteShadingRateValue(ShadingRate::RATE_4X4, &rates[2]);
		wi::vector<uint8_t> data(size_t(width) * height * 2);
		const float* eye_centers = &centers.x;
		for (uint32_t slice = 0; slice < 2; ++slice)
		{
			for (uint32_t y = 0; y < height; ++y)
			{
				for (uint32_t x = 0; x < width; ++x)
				{
					// The middle of the tile, in normalized device coordinates (y goes up):
					const float ndc_x = (float(x) + 0.5f) * float(tile) / float(resolution.x) * 2.0f - 1.0f;
					const float ndc_y = 1.0f - (float(y) + 0.5f) * float(tile) / float(resolution.y) * 2.0f;
					const float dx = ndc_x - eye_centers[slice * 2 + 0];
					const float dy = ndc_y - eye_centers[slice * 2 + 1];
					const float distance = std::sqrt(dx * dx + dy * dy);
					data[(size_t(slice) * height + y) * width + x] =
						distance < foveation.inner_radius ? rates[0] : distance < foveation.outer_radius ? rates[1] : rates[2];
				}
			}
		}
		SubresourceData initdata[2] = {};
		for (uint32_t slice = 0; slice < 2; ++slice)
		{
			initdata[slice].data_ptr = data.data() + size_t(slice) * width * height;
			initdata[slice].row_pitch = width;
			initdata[slice].slice_pitch = width * height;
		}
		TextureDesc desc;
		desc.width = width;
		desc.height = height;
		desc.array_size = 2;
		desc.format = Format::R8_UINT;
		desc.bind_flags = BindFlag::UNORDERED_ACCESS | BindFlag::SHADING_RATE;
		desc.layout = ResourceState::SHADING_RATE_SOURCE;
		device->CreateTexture(&desc, initdata, &stereo_rtShadingRate);
		device->SetName(&stereo_rtShadingRate, "renderpath3D.stereo_rtShadingRate");
		device->CreateTextureSlice(&stereo_rtShadingRate, 0, &rtFoveation);
		device->CreateTextureSlice(&stereo_rtShadingRate, 1, &stereo_secondary->rtFoveation);
		wilog("[RenderPath3D] foveated shading: %ux%u tiles of %u pixels, eye centers (%.2f, %.2f) and (%.2f, %.2f)",
			width, height, tile, centers.x, centers.y, centers.z, centers.w);
	}

	uint32_t RenderPath3D::GetOpaqueRenderPassImages(RenderPassImage* rp, bool stereo_arrays) const
	{
		GraphicsDevice* device = wi::graphics::GetDevice();
		uint32_t rp_count = 0;
		rp[rp_count++] = RenderPassImage::RenderTarget(
			stereo_arrays ? &stereo_rtMain_render : &rtMain_render,
			visibility_shading_in_compute ? RenderPassImage::LoadOp::LOAD : RenderPassImage::LoadOp::CLEAR
		);
		if (!stereo_arrays && device->CheckCapability(GraphicsDeviceCapability::VARIABLE_RATE_SHADING_TIER2) && rtShadingRate.IsValid()) // the shading rate texture is different for every eye
		{
			rp[rp_count++] = RenderPassImage::ShadingRateSource(&rtShadingRate, ResourceState::UNORDERED_ACCESS, ResourceState::UNORDERED_ACCESS);
		}
		if (stereo_arrays && stereo_rtShadingRate.IsValid()) // foveated shading, a slice for every view
		{
			rp[rp_count++] = RenderPassImage::ShadingRateSource(&stereo_rtShadingRate);
		}
		rp[rp_count++] = RenderPassImage::DepthStencil(
			stereo_arrays ? &stereo_depthBuffer_Main : &depthBuffer_Main,
			RenderPassImage::LoadOp::LOAD,
			RenderPassImage::StoreOp::STORE,
			ResourceState::DEPTHSTENCIL,
			ResourceState::DEPTHSTENCIL,
			ResourceState::DEPTHSTENCIL
		);
		return rp_count;
	}

}
