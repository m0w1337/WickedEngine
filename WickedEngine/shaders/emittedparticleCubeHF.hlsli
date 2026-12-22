#ifndef WI_EMITTEDPARTICLE_CUBE_HF
#define WI_EMITTEDPARTICLE_CUBE_HF
#include "globals.hlsli"
#include "ShaderInterop_EmittedParticle.h"

// A particle of EmittedParticleSystem::CUBE. All of a cube is lit alike, its faces differ only by their direction
struct CubeVertexToPixel
{
	float4 pos : SV_POSITION;
	float3 local : LOCAL; // -1 to 1 in the cube
	float clip : SV_ClipDistance0;
	nointerpolation half4 color : COLOR; // rgb: what it reflects of the light from all around, or its own light; a: opacity
	nointerpolation half3 sun : SUN; // what it reflects of the sun on a face straight towards it
	nointerpolation half4 fog : FOG;
	nointerpolation half shaded : SHADED; // how much the faces differ
};

#endif // WI_EMITTEDPARTICLE_CUBE_HF
