#include "globals.hlsli"
#include "emittedparticleCubeHF.hlsli"

[earlydepthstencil]
float4 main(CubeVertexToPixel input) : SV_TARGET
{
	// The face: the axis along which the point is farthest out
	const float3 a = abs(input.local);
	half3 normal = 0;
	if (a.y >= a.x && a.y >= a.z)
		normal.y = input.local.y > 0 ? 1 : -1;
	else if (a.x >= a.z)
		normal.x = input.local.x > 0 ? 1 : -1;
	else
		normal.z = input.local.z > 0 ? 1 : -1;

	// Light from above more than from below, and the two pairs of sides told apart:
	const half around = 0.78 + 0.22 * normal.y - 0.07 * abs(normal.x);
	half3 color = input.color.rgb * lerp(1, around, input.shaded);
	// The sun shines a good way into the smoke, not only on the faces towards it:
	color += input.sun * (0.25 + 0.75 * saturate(dot(normal, GetSunDirection())));
	color = lerp(color, input.fog.rgb, input.fog.a);
	return float4(color, input.color.a);
}
