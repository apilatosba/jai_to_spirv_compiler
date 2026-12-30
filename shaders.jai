#import "File";
#import "ApilaSpirv";
#import "Math"; // the f32 overloads of sin, sqrt, lerp... (see MATH_MODULE_INTRINSICS)

FixedArrayTest :: (data: *RgenData) {
   using spirvIntrinsics;
   x: [3] f32;
   x[1] = x[0];
} @rgen

ArrayShaderData :: struct {
   lights: [] s32;
   tlases: [] u64;
}

ArrayShader :: (data: *ArrayShaderData) {
   using spirvIntrinsics;
   payload: RgenPayload; @payload

   light := data.lights[2];
   count := data.lights.count;
   light2 := data.lights.data.*;
   TraceRay(data.tlases[light], xx count, xx light2, 0, 0, 0, f32x3.{0,0,0}, 0, f32x3.{0,0,0}, 0, *payload);
} @rgen

RgenData :: struct {
   tlas:        u64;
   imageOffset: s32;
   lights: *s32;
}

RgenPayload :: struct {
   visible: bool;
   hitColor: f32x4;
}

RgenShader :: (data: *RgenData) {
   using spirvIntrinsics;
   // // Get the coordinates of the current pixel
   // ivec2 pixelCoords = ivec2(gl_LaunchIDEXT.xy);
   // vec2 dims = vec2(gl_LaunchSizeEXT.xy);

   // // Normalize coordinates to a range from -1.0 to 1.0
   // vec2 uv = (vec2(pixelCoords) + vec2(0.5)) / dims;
   // vec2 d = uv * 2.0 - 1.0;

   // // Set up a simple camera looking forward down the Z axis
   // vec3 origin    = vec3(0.0, 0.0, -2.0);
   // vec3 direction = normalize(vec3(d.x, d.y, 1.0));

   // uint rayFlags = gl_RayFlagsOpaqueEXT;
   // float tMin    = 0.001;
   // float tMax    = 1000.0;

   // // this doesnt terminate (program behaves the same if i put an infinite loop here instead)
   // traceRayEXT(
   //    tlas[rgenData.tlas],                 // acceleration structure
   //    rayFlags,       // rayFlags
   //    0xFF,           // cullMask
   //    0,              // sbtRecordOffset
   //    0,              // sbtRecordStride
   //    0,              // missIndex
   //    origin,         // ray origin
   //    tMin,           // ray min range
   //    direction,      // ray direction
   //    tMax,           // ray max range
   //    0               // payload location index
   // );

   // // Write the color returned by the hit or miss shader to our image
   // imageStore(image[rgenData.imageOffset], pixelCoords, vec4(hitColor, 1.0));
   payload: RgenPayload; @payload

   pixelCoordinates := s32x2.{xx launchid.x, xx launchid.y};
   dimensions := f32x2.{xx launchsize.x, xx launchsize.y};
   uv := (vectorcast(f32x2, pixelCoordinates) + f32x2.{0.5, 0.5}) / dimensions;
   d := uv * 2.0 - 1.0;
   origin := f32x3.{0,0,-2};
   direction := normalize(f32x3.{d.x, d.y, 1});
   rayFlags := RayFlags.Opaque;
   tMin := 0.0001;
   tMax := 1000.0;

   payload.hitColor = f32x4.{1,0,1,1};
   TraceRay(data.tlas, rayFlags, 0xFF, 0, 0, 0, origin, tMin, direction, tMax, *payload);
   ImageWrite(images[data.imageOffset], pixelCoordinates, payload.hitColor);
} @rgen

RchitData :: struct {
   imageOffset: s32;
}

RchitShader :: (data: *RchitData) {
   using spirvIntrinsics;
   payload: RgenPayload; @payloadin
   payload.visible = false;
   payload.hitColor = f32x4.{1,0,0,1};
} @rchit

RmissData :: struct {
}

RmissShader :: (data: *RmissData) {
   using spirvIntrinsics;
   payload: RgenPayload; @payloadin
   payload.visible = true;
   payload.hitColor = f32x4.{0,0,1,1};
} @rmiss

MeshOutVertex :: struct {
   uv: f32x2;
}
MeshOutPrimitive :: struct { }
FragmentData :: struct {
   imageIndex:    s32;
   samplerIndex:  s32;
}
MeshData :: struct {
   offset: float;
   xd:     *float;
}

DereferenceTest :: (mOutVertex: [] MeshOutVertex, mOutPrimitive: [] MeshOutPrimitive, data: *MeshData) {
   using spirvIntrinsics;
   f := data.xd.*;
   data.xd.* = 6;

   f = (.*) data.xd;
   (.*) data.xd = 9;
} @mesh @1_1_1 @1_1 @triangles

AddressOfTest :: (mOutVertex: [] MeshOutVertex, mOutPrimitive: [] MeshOutPrimitive, data: *MeshData) {
   using spirvIntrinsics;
   p := *data.offset;
} @mesh @1_1_1 @1_1 @triangles

MeshShader :: (mOutVertex: [] MeshOutVertex, mOutPrimitive: [] MeshOutPrimitive, data: *MeshData) {
   using spirvIntrinsics;
   SetMeshOutputs(4, 2);

   a :s32= 4;
   b :s64= 6;
   if (a < b) {
      meshvertices[0].position = .{ -1, -1, 0.5, 1 };
      meshvertices[1].position = .{  1, -1, 0.5, 1 };
      meshvertices[2].position = .{  1,  1, 0.5, 1 };
      meshvertices[3].position = .{ -1,  1, 0.5, 1 };
   }

   c := 0;
   while true {
      if (c < 10) {
         c += 1;
         continue;
      }
      mOutVertex[0].uv = .{ 0, 0 + data.offset };
      mOutVertex[1].uv = .{ 1, 0 + data.offset };
      mOutVertex[2].uv = .{ 1, 1 + data.offset };
      mOutVertex[3].uv = .{ 0, 1 + data.offset };
      break;
   }

   meshtriangles[0] = .{ 0, 1, 2 };
   meshtriangles[1] = .{ 0, 2, 3 };
} @mesh @1_1_1 @4_2 @triangles

FragmentShader :: (mOutVertex: MeshOutVertex, mOutPrimitive: MeshOutPrimitive, data: *FragmentData) -> f32x4 {
   using spirvIntrinsics;
   return ImageSample(images[data.imageIndex], samplers[data.samplerIndex], mOutVertex.uv);
} @fragment

MacroSetPosition :: (value: float) #expand {
   using spirvIntrinsics;
   meshvertices[0].position = .{ value, value, value, 1 };
}

MacroDouble :: (value: float) -> float #expand {
   using spirvIntrinsics;
   return value * 2;
}

MacroShader :: (mOutVertex: [] MeshOutVertex, mOutPrimitive: [] MeshOutPrimitive, data: *MeshData) {
   using spirvIntrinsics;
   value := MacroDouble(data.offset);
   MacroSetPosition(value);
   mOutVertex[0].uv = .{ value, value };
} @mesh @1_1_1 @1_1 @triangles


FunctionCallTest :: (mOutVertex: [] MeshOutVertex, mOutPrimitive: [] MeshOutPrimitive, data: *MeshData) {
   using spirvIntrinsics;
   FresnelSchlick(0, f32x3.{0, 0, 0});
} @mesh @1_1_1 @1_1 @triangles

main :: () {
   using spirvIntrinsics;
   PbrMesh(.[], .[], null);
}


Meshlet :: struct {
	vertexOffset:   u32;
	triangleOffset: u32;
	vertexCount:    u32;
	triangleCount:  u32;
};

// not aligned, will work!
// but align them anyways in real programs :)
LoadedModelVertex :: struct {
	position:   f32x3;
	uv:         f32x2;
	normal:     f32x3;
};

CameraMatrices :: struct {
	view:          mat4;
	projection:    mat4;
};

PointLight :: struct {
	position:   f32x3;
	radius:     f32;
	color:      f32x3;
	intensity:  f32;
};

PbrMeshOutVertex :: struct {
   normal:          f32x3;
   uv:              f32x2;
   worldPosition:   f32x3;
}

PbrMeshOutPrimitive :: struct {

}

PbrData :: struct {
   meshlets:            *Meshlet;
   meshletVertices:     *u32;
   meshletTriangles:    *u8;
   vertices:            *LoadedModelVertex;

   modelMatrices:    *mat4;
   modelMatrixIdx:   u32;
   cameraMatrices:   *CameraMatrices;
   cameraMatrixIdx:  u32;
   pointLights:      *PointLight;
   pointLightCount:  s32;

   irradianceMapIdx:    u32;
   prefilterMapIdx:     u32;
   brdfLutIdx:          u32;
   albedoMapIdx:        u32;
   normalMapIdx:        u32;
   metallicMapIdx:      u32;
   roughnessMapIdx:     u32;
   aoMapIdx:            u32;
   samplerIdx:          u32;

   prefilterMapMipLevels: u32;
}

PbrMesh :: (mOutVertex: [] PbrMeshOutVertex, mOutPrimitive: [] PbrMeshOutPrimitive, data: *PbrData) {
   using spirvIntrinsics;
   meshlet := data.meshlets[workgroupid.x]; // (data->meshlets + workgroupid.x).*
   SetMeshOutputs(meshlet.vertexCount, meshlet.triangleCount);

   model := data.modelMatrices[data.modelMatrixIdx];
   camera := data.cameraMatrices[data.cameraMatrixIdx];

   if (localinvocationid.x < meshlet.vertexCount) {
      vertexIdx := data.meshletVertices[meshlet.vertexOffset + localinvocationid.x];
      vertex := data.vertices[vertexIdx];

      // no swizzling. yikes
      worldPosition := model * f32x4.{vertex.position.x, vertex.position.y, vertex.position.z, 1.0};
      meshvertices[localinvocationid.x].position = mul(camera.projection, camera.view) * worldPosition;
      mOutVertex[localinvocationid.x].normal = vertex.normal;
      mOutVertex[localinvocationid.x].uv = vertex.uv;
      mOutVertex[localinvocationid.x].worldPosition = .{worldPosition.x, worldPosition.y, worldPosition.z};
   }

   if (localinvocationid.x < meshlet.triangleCount) {
      offset := meshlet.triangleOffset + localinvocationid.x * 3;
      meshtriangles[localinvocationid.x] = s32x3.{data.meshletTriangles[offset], data.meshletTriangles[offset + 1], data.meshletTriangles[offset + 2]};
   }
} @mesh @128_1_1 @128_128 @triangles

PbrFragment :: (v: PbrMeshOutVertex, p: PbrMeshOutPrimitive, data: *PbrData) -> f32x4 {
   using spirvIntrinsics;
   albedo4   := ImageSample(images[data.albedoMapIdx], samplers[data.samplerIdx], v.uv);
   albedo    := f32x3.{albedo4.x, albedo4.y, albedo4.z};
   metallic  := ImageSample(images[data.metallicMapIdx], samplers[data.samplerIdx], v.uv).x;
   roughness := ImageSample(images[data.roughnessMapIdx], samplers[data.samplerIdx], v.uv).x;
   ao        := ImageSample(images[data.aoMapIdx], samplers[data.samplerIdx], v.uv).x;

   camera := data.cameraMatrices[data.cameraMatrixIdx];

   cameraPosition := GetCameraPositionFromViewMatrix(camera.view);
   N := GetNormalFromMap(data.normalMapIdx, data.samplerIdx, v.uv, v.worldPosition, v.normal);
   V := normalize(cameraPosition - v.worldPosition);
   R := reflect(-V, N);

   F0 := f32x3.{0.04, 0.04, 0.04};
   F0 = lerp(F0, albedo, f32x3.{ metallic, metallic, metallic });

   Lo := f32x3.{0, 0, 0};

   {
      i: s32 = 0;
      while (i < data.pointLightCount) {
         light := data.pointLights[i];

         L := normalize(light.position - v.worldPosition);
         H := normalize(V + L);
         distance := length(light.position - v.worldPosition);
         attenuation := 1.0 / (distance * distance);
         radiance := light.color * f32x3.{attenuation, attenuation, attenuation};

         NDF := DistributionGGX(N, H, roughness);
         G := GeometrySmithDirect(N, V, L, roughness);
         F := FresnelSchlick(max(dot(H, V), 0.0), F0);

         numerator := f32x3.{NDF, NDF, NDF} * f32x3.{G, G, G} * F;
         denominator := 4.0 * max(dot(N, V), 0.0) * max(dot(N, L), 0.0) + 0.0001;
         specular := numerator / f32x3.{denominator, denominator, denominator};

         kS := F;
         kD := f32x3.{1.0, 1.0, 1.0} - kS;
         oneMinusMetallic := 1.0 - metallic;
         kD *= f32x3.{oneMinusMetallic, oneMinusMetallic, oneMinusMetallic};

         NdotL := max(dot(N, L), 0.0);
         Lo += (kD * albedo / f32x3.{PI, PI, PI} + specular) * radiance * f32x3.{NdotL, NdotL, NdotL};

         i += 1;
      }
   }

   F := FresnelSchlickRoughness(max(dot(N, V), 0.0), F0, roughness);
   kS := F;
   kD := f32x3.{1.0, 1.0, 1.0} - kS;
   oneMinusMetallic := 1.0 - metallic;
   kD *= f32x3.{oneMinusMetallic, oneMinusMetallic, oneMinusMetallic};
   irradiance4 := ImageSample(images[data.irradianceMapIdx], samplers[data.samplerIdx], DirectionToEquirectangularUv(N));
   irradiance := f32x3.{irradiance4.x, irradiance4.y, irradiance4.z};
   diffuse := irradiance * albedo;

   prefilteredColor4 := ImageSampleLod(images[data.prefilterMapIdx], samplers[data.samplerIdx], DirectionToEquirectangularUv(R), roughness * (data.prefilterMapMipLevels - 1));
   prefilteredColor := f32x3.{prefilteredColor4.x, prefilteredColor4.y, prefilteredColor4.z};
   brdf4 := ImageSample(images[data.brdfLutIdx], samplers[data.samplerIdx], f32x2.{max(dot(N, V), 0.0), roughness});
   brdf := f32x2.{brdf4.x, brdf4.y};
   specular := prefilteredColor * (F * f32x3.{brdf.x, brdf.x, brdf.x} + f32x3.{brdf.y, brdf.y, brdf.y});

   ambient := (kD * diffuse + specular) * f32x3.{ao, ao, ao};

   color := ambient + Lo;
   color = color / (color + f32x3.{1.0, 1.0, 1.0});

   return f32x4.{color.x, color.y, color.z, 1.0};
} @fragment


// https://learnopengl.com/PBR/IBL/Diffuse-irradiance
DirectionToEquirectangularUv :: (v_: f32x3) -> f32x2 {
   using spirvIntrinsics;
   v := normalize(v_);
   invAtan := f32x2.{0.1591, 0.3183};
   uv := f32x2.{atan2(v.z, v.x), asin(v.y)};
   uv *= invAtan;

   uv += 0.5;
   return uv;
}

// https://learnopengl.com/code_viewer_gh.php?code=src/6.pbr/2.2.2.ibl_specular_textured/2.2.2.pbr.fs
FresnelSchlickRoughness :: (cosTheta: f32, F0: f32x3, roughness: f32) -> f32x3 {
   using spirvIntrinsics;
   t := pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
   return F0 + (max(f32x3.{1.0 - roughness, 1.0 - roughness, 1.0 - roughness}, F0) - F0) * t;
}

// https://learnopengl.com/PBR/Lighting
FresnelSchlick :: (cosTheta: f32, F0: f32x3) -> f32x3 {
   using spirvIntrinsics;
   t := pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
   return F0 + (1.0 - F0) * t;
}

// https://learnopengl.com/PBR/Lighting
GeometrySchlickGGXDirect :: (NdotV: f32, roughness: f32) -> f32 {
   using spirvIntrinsics;
   r := (roughness + 1.0);
   k := (r*r) / 8.0;

   num   := NdotV;
   denom := NdotV * (1.0 - k) + k;

   return num / denom;
}

// https://learnopengl.com/PBR/Lighting
GeometrySmithDirect :: (N: f32x3, V: f32x3, L: f32x3, roughness: f32) -> f32 {
   using spirvIntrinsics;
   NdotV := max(dot(N, V), 0.0);
   NdotL := max(dot(N, L), 0.0);
   ggx2  := GeometrySchlickGGXDirect(NdotV, roughness);
   ggx1  := GeometrySchlickGGXDirect(NdotL, roughness);

   return ggx1 * ggx2;
}

DistributionGGX :: (N: f32x3, H: f32x3, roughness: f32) -> f32 {
   using spirvIntrinsics;
   a := roughness*roughness;
   a2 := a*a;
   NdotH := max(dot(N, H), 0.0);
   NdotH2 := NdotH*NdotH;

   num := a2;
   denom := (NdotH2 * (a2 - 1.0) + 1.0);
   denom = PI * denom * denom;

   return num / denom;
}

GetNormalFromMap :: (normalMapIdx: u32, samplerIdx: u32, uv: f32x2, worldPosition: f32x3, vertexNormal: f32x3) -> f32x3 {
   using spirvIntrinsics;
   tangentNormal4 := ImageSample(images[normalMapIdx], samplers[samplerIdx], uv);
   tangentNormal := f32x3.{tangentNormal4.x, tangentNormal4.y, tangentNormal4.z} * f32x3.{2, 2, 2} - f32x3.{1, 1, 1};

   Q1 := ddx(worldPosition);
   Q2 := ddy(worldPosition);
   st1 := ddx(uv);
   st2 := ddy(uv);

   N := normalize(vertexNormal);
   T := normalize(Q1*f32x3.{st2.y, st2.y, st2.y} - Q2*f32x3.{st1.y, st1.y, st1.y});
   B := -normalize(cross(N, T));
   TBN: mat3;
   TBN[0] = T;
   TBN[1] = B;
   TBN[2] = N;

   return normalize(TBN * tangentNormal);
}

GetCameraPositionFromViewMatrix :: (view: mat4) -> f32x3 {
   using spirvIntrinsics;
   v := inverse(view)[3];
   return f32x3.{v.x, v.y, v.z};
}


// #version 460

// #extension GL_EXT_mesh_shader : require
// #extension GL_EXT_shader_8bit_storage : require
// #extension GL_GOOGLE_include_directive: require
// #extension GL_EXT_debug_printf: require

// #include "include/apila.glsl"

// layout(binding = MESHLETS_SSBO_BINDING_POINT)            readonly buffer Meshlets { Meshlet meshlets[]; };
// layout(binding = MESHLETS_VERTICES_SSBO_BINDING_POINT)   readonly buffer MeshletVertices { uint meshletVertices[]; };
// layout(binding = MESHLETS_TRIANGLES_SSBO_BINDING_POINT)  readonly buffer MeshletTriangles { uint8_t meshletTriangles[]; };
// layout(binding = VERTICES_SSBO_BINDING_POINT)            readonly buffer Vertices { LoadedModelVertex vertices[]; };

// layout(binding = MODEL_MATRICES_SSBO_BINDING_POINT) readonly buffer ModelMatrices {
//    mat4 modelMatrices[];
// };

// layout(binding = CAMERA_MATRICES_SSBO_BINDING_POINT) readonly buffer Cameras {
//    CameraMatrices cameraMatrices[];
// };

// layout (binding = POINT_LIGHTS_SSBO_BINDING_POINT) readonly buffer PointLights {
//    uint pointLightCount;
//    uint padding0;
//    uint padding1;
//    uint padding2;
//    PointLight pointLights[];
// };

// layout(binding = PBR_IRRADIANCE_MAP_BINDING_POINT)                uniform sampler2D irradianceMap; // equirectangular
// layout(binding = PBR_PREFILTERED_ENVIRONMENT_MAP_BINDING_POINT)   uniform sampler2D prefilterMap; // equirectangular
// layout(binding = PBR_BRDF_LUT_BINDING_POINT)                      uniform sampler2D brdfLut; // brdf integration map
// layout(binding = PBR_ALBEDO_MAP_BINDING_POINT)                    uniform sampler2D albedoMap;
// layout(binding = PBR_NORMAL_MAP_BINDING_POINT)                    uniform sampler2D normalMap;
// layout(binding = PBR_METALLIC_MAP_BINDING_POINT)                  uniform sampler2D metallicMap;
// layout(binding = PBR_ROUGHNESS_MAP_BINDING_POINT)                 uniform sampler2D roughnessMap;
// layout(binding = PBR_AO_MAP_BINDING_POINT)                        uniform sampler2D aoMap;

// layout(push_constant) uniform PC {
//    uint cameraMatrixIdx;
//    uint modelMatrixIdx;
//    uint prefilterMapMipLevels;
//    // vec3 albedo;
//    // float metallic;
//    // float roughness;
//    // float ao;
// };


// #ifdef APILA_MESH_SHADER

// layout(local_size_x = MESHLET_PIPELINE_LOCAL_SIZE_X) in;
// layout(triangles, max_vertices = MESHLET_PIPELINE_MAX_VERTICES, max_primitives = MESHLET_PIPELINE_MAX_PRIMITIVES) out;

// layout(location = 0) out vec3[] vNormal;
// layout(location = 1) out vec2[] vUv;
// layout(location = 2) out vec3[] vWorldPosition;

// void ApilaMS() {
//    Meshlet meshlet = meshlets[gl_WorkGroupID.x];
//    SetMeshOutputsEXT(meshlet.vertexCount, meshlet.triangleCount);

//    mat4 model = modelMatrices[modelMatrixIdx];
//    CameraMatrices camera = cameraMatrices[cameraMatrixIdx];

//    if (gl_LocalInvocationID.x < meshlet.vertexCount) {
//       uint vertexIndex = meshletVertices[meshlet.vertexOffset + gl_LocalInvocationID.x];
//       LoadedModelVertex vertex = vertices[vertexIndex];

//       vec4 worldPosition = model * vec4(vertex.position.xyz, 1.0);
//       gl_MeshVerticesEXT[gl_LocalInvocationID.x].gl_Position = TransformPosition(camera.projection * camera.view, worldPosition);
//       vNormal[gl_LocalInvocationID.x] = vertex.normal.xyz;
//       vUv[gl_LocalInvocationID.x] = vertex.uv.xy;
//       vWorldPosition[gl_LocalInvocationID.x] = worldPosition.xyz;
//    }

//    if (gl_LocalInvocationID.x < meshlet.triangleCount) {
//       uint offset = meshlet.triangleOffset + gl_LocalInvocationID.x * 3;
//       gl_PrimitiveTriangleIndicesEXT[gl_LocalInvocationID.x] = uvec3(meshletTriangles[offset], meshletTriangles[offset + 1], meshletTriangles[offset + 2]);
//    }
// }

// #endif // APILA_MESH_SHADER


// #ifdef APILA_FRAGMENT_SHADER

// layout(location = 0) in vec3 vNormal;
// layout(location = 1) in vec2 vUv;
// layout(location = 2) in vec3 vWorldPosition;

// layout(location = 0) out vec4 fragColor;

// void ApilaFS() {
//    vec3 albedo     = pow(ImageSample(albedoMap, vUv).rgb, vec3(2.2)); // (apila, 04/07/25) if you set the format to srgb then you dont need this pow
//    float metallic  = ImageSample(metallicMap, vUv).r;
//    float roughness = ImageSample(roughnessMap, vUv).r;
//    float ao        = ImageSample(aoMap, vUv).r;

//    CameraMatrices camera = cameraMatrices[cameraMatrixIdx];

//    vec3 cameraPosition = GetCameraPositionFromViewMatrix(camera.view);
//    vec3 N = GetNormalFromMap(normalMap, vUv, vWorldPosition, vNormal);
//    vec3 V = normalize(cameraPosition - vWorldPosition);
//    vec3 R = reflect(-V, N);

//    vec3 F0 = vec3(0.04);
//    F0 = mix(F0, albedo, metallic);

//    // reflectance equation
//    vec3 Lo = vec3(0.0);
//    for(int i = 0; i < pointLightCount; i++) {
//       PointLight pointLight = pointLights[i];

//       // calculate per-light radiance
//       vec3 L = normalize(pointLight.position - vWorldPosition);
//       vec3 H = normalize(V + L);
//       float distance    = length(pointLight.position - vWorldPosition);
//       float attenuation = 1.0 / (distance * distance);
//       vec3 radiance     = pointLight.color * attenuation;

//       // cook-torrance brdf
//       float NDF = DistributionGGX(N, H, roughness);
//       float G   = GeometrySmithDirect(N, V, L, roughness);
//       vec3 F    = FresnelSchlick(max(dot(H, V), 0.0), F0);

//       vec3 numerator    = NDF * G * F;
//       float denominator = 4.0 * max(dot(N, V), 0.0) * max(dot(N, L), 0.0) + 0.0001;
//       vec3 specular     = numerator / denominator;

//       vec3 kS = F;
//       vec3 kD = vec3(1.0) - kS;
//       kD *= 1.0 - metallic;

//       // add to outgoing radiance Lo
//       float NdotL = max(dot(N, L), 0.0);
//       Lo += (kD * albedo / PI + specular) * radiance * NdotL;
//    }

//    // ambient lighting (we now use IBL as the ambient term)
//    vec3 F = FresnelSchlickRoughness(max(dot(N, V), 0.0), F0, roughness);
//    vec3 kS = F;
//    vec3 kD = 1.0 - kS;
//    kD *= 1.0 - metallic;
//    vec3 irradiance = ImageSample(irradianceMap, DirectionToEquirectangularUv(N)).rgb;
//    vec3 diffuse = irradiance * albedo;

//    vec3 prefilteredColor = textureLod(prefilterMap, DirectionToEquirectangularUv(R),  roughness * (prefilterMapMipLevels - 1)).rgb;
//    vec2 brdf  = ImageSample(brdfLut, vec2(max(dot(N, V), 0.0), roughness)).rg;
//    vec3 specular = prefilteredColor * (F * brdf.x + brdf.y);

//    vec3 ambient = (kD * diffuse + specular) * ao;

//    vec3 color = ambient + Lo;
//    color = color / (color + vec3(1.0));
//    // color = pow(color, vec3(1.0/2.2)); // my swapchain is already srgb nonlinear.

//    fragColor = vec4(color, 1.0);
// }

// #endif // APILA_FRAGMENT_SHADER

// ; SPIR-V
// ; Version: 1.6
// ; Generator: Khronos Glslang Reference Front End; 11
// ; Bound: 249
// ; Schema: 0
//                OpCapability StorageBuffer8BitAccess
//                OpCapability MeshShadingEXT
//                OpExtension "SPV_EXT_mesh_shader"
//           %1 = OpExtInstImport "GLSL.std.450"
//                OpMemoryModel Logical GLSL450
//                OpEntryPoint MeshEXT %ApilaMS "ApilaMS" %_ %gl_WorkGroupID %__0 %__1 %__2 %gl_LocalInvocationID %__3 %__4 %gl_MeshVerticesEXT %vNormal %vUv %vWorldPosition %gl_PrimitiveTriangleIndicesEXT %__5 %__6 %irradianceMap %prefilterMap %brdfLut %albedoMap %normalMap %metallicMap %roughnessMap %aoMap
//                OpExecutionModeId %ApilaMS LocalSizeId %uint_128 %uint_1 %uint_1
//                OpExecutionMode %ApilaMS OutputVertices 128
//                OpExecutionMode %ApilaMS OutputPrimitivesEXT 128
//                OpExecutionMode %ApilaMS OutputTrianglesEXT

//                ; Debug Information
//                OpSource GLSL 460
//                OpSourceExtension "GL_EXT_debug_printf"
//                OpSourceExtension "GL_EXT_mesh_shader"
//                OpSourceExtension "GL_EXT_shader_8bit_storage"
//                OpSourceExtension "GL_GOOGLE_cpp_style_line_directive"
//                OpSourceExtension "GL_GOOGLE_include_directive"
//                OpName %ApilaMS "ApilaMS"            ; id %4
//                OpName %TransformPosition_mf44_vf4_ "TransformPosition(mf44;vf4;"    ; id %17
//                OpName %mvp "mvp"                                                    ; id %15
//                OpName %position "position"                                          ; id %16
//                OpName %Meshlet "Meshlet"                                            ; id %24
//                OpMemberName %Meshlet 0 "vertexOffset"
//                OpMemberName %Meshlet 1 "triangleOffset"
//                OpMemberName %Meshlet 2 "vertexCount"
//                OpMemberName %Meshlet 3 "triangleCount"
//                OpName %meshlet "meshlet"            ; id %26
//                OpName %Meshlet_0 "Meshlet"          ; id %27
//                OpMemberName %Meshlet_0 0 "vertexOffset"
//                OpMemberName %Meshlet_0 1 "triangleOffset"
//                OpMemberName %Meshlet_0 2 "vertexCount"
//                OpMemberName %Meshlet_0 3 "triangleCount"
//                OpName %Meshlets "Meshlets"          ; id %29
//                OpMemberName %Meshlets 0 "meshlets"
//                OpName %_ ""                         ; id %31
//                OpName %gl_WorkGroupID "gl_WorkGroupID"  ; id %36
//                OpName %model "model"                    ; id %52
//                OpName %ModelMatrices "ModelMatrices"    ; id %54
//                OpMemberName %ModelMatrices 0 "modelMatrices"
//                OpName %__0 ""                       ; id %56
//                OpName %PC "PC"                      ; id %57
//                OpMemberName %PC 0 "cameraMatrixIdx"
//                OpMemberName %PC 1 "modelMatrixIdx"
//                OpMemberName %PC 2 "prefilterMapMipLevels"
//                OpName %__1 ""                       ; id %59
//                OpName %CameraMatrices "CameraMatrices"  ; id %67
//                OpMemberName %CameraMatrices 0 "view"
//                OpMemberName %CameraMatrices 1 "projection"
//                OpName %camera "camera"              ; id %69
//                OpName %CameraMatrices_0 "CameraMatrices"    ; id %70
//                OpMemberName %CameraMatrices_0 0 "view"
//                OpMemberName %CameraMatrices_0 1 "projection"
//                OpName %Cameras "Cameras"            ; id %72
//                OpMemberName %Cameras 0 "cameraMatrices"
//                OpName %__2 ""                       ; id %74
//                OpName %gl_LocalInvocationID "gl_LocalInvocationID"  ; id %81
//                OpName %vertexIndex "vertexIndex"                    ; id %90
//                OpName %MeshletVertices "MeshletVertices"            ; id %92
//                OpMemberName %MeshletVertices 0 "meshletVertices"
//                OpName %__3 ""                       ; id %94
//                OpName %LoadedModelVertex "LoadedModelVertex"    ; id %105
//                OpMemberName %LoadedModelVertex 0 "position"
//                OpMemberName %LoadedModelVertex 1 "padding0"
//                OpMemberName %LoadedModelVertex 2 "uv"
//                OpMemberName %LoadedModelVertex 3 "padding1"
//                OpMemberName %LoadedModelVertex 4 "normal"
//                OpMemberName %LoadedModelVertex 5 "padding2"
//                OpName %vertex "vertex"              ; id %107
//                OpName %LoadedModelVertex_0 "LoadedModelVertex"  ; id %108
//                OpMemberName %LoadedModelVertex_0 0 "position"
//                OpMemberName %LoadedModelVertex_0 1 "padding0"
//                OpMemberName %LoadedModelVertex_0 2 "uv"
//                OpMemberName %LoadedModelVertex_0 3 "padding1"
//                OpMemberName %LoadedModelVertex_0 4 "normal"
//                OpMemberName %LoadedModelVertex_0 5 "padding2"
//                OpName %Vertices "Vertices"          ; id %110
//                OpMemberName %Vertices 0 "vertices"
//                OpName %__4 ""                       ; id %112
//                OpName %worldPosition "worldPosition"    ; id %118
//                OpName %gl_MeshPerVertexEXT "gl_MeshPerVertexEXT"    ; id %130
//                OpMemberName %gl_MeshPerVertexEXT 0 "gl_Position"
//                OpMemberName %gl_MeshPerVertexEXT 1 "gl_PointSize"
//                OpMemberName %gl_MeshPerVertexEXT 2 "gl_ClipDistance"
//                OpMemberName %gl_MeshPerVertexEXT 3 "gl_CullDistance"
//                OpName %gl_MeshVerticesEXT "gl_MeshVerticesEXT"  ; id %133
//                OpName %param "param"                            ; id %141
//                OpName %param_0 "param"                          ; id %142
//                OpName %vNormal "vNormal"                        ; id %149
//                OpName %vUv "vUv"                                ; id %159
//                OpName %vWorldPosition "vWorldPosition"          ; id %167
//                OpName %offset "offset"                          ; id %180
//                OpName %gl_PrimitiveTriangleIndicesEXT "gl_PrimitiveTriangleIndicesEXT"  ; id %190
//                OpName %MeshletTriangles "MeshletTriangles"                              ; id %195
//                OpMemberName %MeshletTriangles 0 "meshletTriangles"
//                OpName %__5 ""                       ; id %197
//                OpName %PointLight "PointLight"      ; id %232
//                OpMemberName %PointLight 0 "position"
//                OpMemberName %PointLight 1 "radius"
//                OpMemberName %PointLight 2 "color"
//                OpMemberName %PointLight 3 "intensity"
//                OpName %PointLights "PointLights"    ; id %234
//                OpMemberName %PointLights 0 "pointLightCount"
//                OpMemberName %PointLights 1 "padding0"
//                OpMemberName %PointLights 2 "padding1"
//                OpMemberName %PointLights 3 "padding2"
//                OpMemberName %PointLights 4 "pointLights"
//                OpName %__6 ""                       ; id %236
//                OpName %irradianceMap "irradianceMap"    ; id %240
//                OpName %prefilterMap "prefilterMap"      ; id %241
//                OpName %brdfLut "brdfLut"                ; id %242
//                OpName %albedoMap "albedoMap"            ; id %243
//                OpName %normalMap "normalMap"            ; id %244
//                OpName %metallicMap "metallicMap"        ; id %245
//                OpName %roughnessMap "roughnessMap"      ; id %246
//                OpName %aoMap "aoMap"                    ; id %247

//                ; Annotations
//                OpMemberDecorate %Meshlet_0 0 Offset 0
//                OpMemberDecorate %Meshlet_0 1 Offset 4
//                OpMemberDecorate %Meshlet_0 2 Offset 8
//                OpMemberDecorate %Meshlet_0 3 Offset 12
//                OpDecorate %_runtimearr_Meshlet_0 ArrayStride 16
//                OpDecorate %Meshlets Block
//                OpMemberDecorate %Meshlets 0 NonWritable
//                OpMemberDecorate %Meshlets 0 Offset 0
//                OpDecorate %_ NonWritable
//                OpDecorate %_ Binding 3
//                OpDecorate %_ DescriptorSet 0
//                OpDecorate %gl_WorkGroupID BuiltIn WorkgroupId
//                OpDecorate %_runtimearr_mat4v4float ArrayStride 64
//                OpDecorate %ModelMatrices Block
//                OpMemberDecorate %ModelMatrices 0 ColMajor
//                OpMemberDecorate %ModelMatrices 0 MatrixStride 16
//                OpMemberDecorate %ModelMatrices 0 NonWritable
//                OpMemberDecorate %ModelMatrices 0 Offset 0
//                OpDecorate %__0 NonWritable
//                OpDecorate %__0 Binding 1
//                OpDecorate %__0 DescriptorSet 0
//                OpDecorate %PC Block
//                OpMemberDecorate %PC 0 Offset 0
//                OpMemberDecorate %PC 1 Offset 4
//                OpMemberDecorate %PC 2 Offset 8
//                OpMemberDecorate %CameraMatrices_0 0 ColMajor
//                OpMemberDecorate %CameraMatrices_0 0 MatrixStride 16
//                OpMemberDecorate %CameraMatrices_0 0 Offset 0
//                OpMemberDecorate %CameraMatrices_0 1 ColMajor
//                OpMemberDecorate %CameraMatrices_0 1 MatrixStride 16
//                OpMemberDecorate %CameraMatrices_0 1 Offset 64
//                OpDecorate %_runtimearr_CameraMatrices_0 ArrayStride 128
//                OpDecorate %Cameras Block
//                OpMemberDecorate %Cameras 0 NonWritable
//                OpMemberDecorate %Cameras 0 Offset 0
//                OpDecorate %__2 NonWritable
//                OpDecorate %__2 Binding 0
//                OpDecorate %__2 DescriptorSet 0
//                OpDecorate %gl_LocalInvocationID BuiltIn LocalInvocationId
//                OpDecorate %_runtimearr_uint ArrayStride 4
//                OpDecorate %MeshletVertices Block
//                OpMemberDecorate %MeshletVertices 0 NonWritable
//                OpMemberDecorate %MeshletVertices 0 Offset 0
//                OpDecorate %__3 NonWritable
//                OpDecorate %__3 Binding 4
//                OpDecorate %__3 DescriptorSet 0
//                OpMemberDecorate %LoadedModelVertex_0 0 Offset 0
//                OpMemberDecorate %LoadedModelVertex_0 1 Offset 12
//                OpMemberDecorate %LoadedModelVertex_0 2 Offset 16
//                OpMemberDecorate %LoadedModelVertex_0 3 Offset 24
//                OpMemberDecorate %LoadedModelVertex_0 4 Offset 32
//                OpMemberDecorate %LoadedModelVertex_0 5 Offset 44
//                OpDecorate %_runtimearr_LoadedModelVertex_0 ArrayStride 48
//                OpDecorate %Vertices Block
//                OpMemberDecorate %Vertices 0 NonWritable
//                OpMemberDecorate %Vertices 0 Offset 0
//                OpDecorate %__4 NonWritable
//                OpDecorate %__4 Binding 6
//                OpDecorate %__4 DescriptorSet 0
//                OpDecorate %gl_MeshPerVertexEXT Block
//                OpMemberDecorate %gl_MeshPerVertexEXT 0 BuiltIn Position
//                OpMemberDecorate %gl_MeshPerVertexEXT 1 BuiltIn PointSize
//                OpMemberDecorate %gl_MeshPerVertexEXT 2 BuiltIn ClipDistance
//                OpMemberDecorate %gl_MeshPerVertexEXT 3 BuiltIn CullDistance
//                OpDecorate %vNormal Location 0
//                OpDecorate %vUv Location 1
//                OpDecorate %vWorldPosition Location 2
//                OpDecorate %gl_PrimitiveTriangleIndicesEXT BuiltIn PrimitiveTriangleIndicesEXT
//                OpDecorate %_runtimearr_uchar ArrayStride 1
//                OpDecorate %MeshletTriangles Block
//                OpMemberDecorate %MeshletTriangles 0 NonWritable
//                OpMemberDecorate %MeshletTriangles 0 Offset 0
//                OpDecorate %__5 NonWritable
//                OpDecorate %__5 Binding 5
//                OpDecorate %__5 DescriptorSet 0
//                OpMemberDecorate %PointLight 0 Offset 0
//                OpMemberDecorate %PointLight 1 Offset 12
//                OpMemberDecorate %PointLight 2 Offset 16
//                OpMemberDecorate %PointLight 3 Offset 28
//                OpDecorate %_runtimearr_PointLight ArrayStride 32
//                OpDecorate %PointLights Block
//                OpMemberDecorate %PointLights 0 NonWritable
//                OpMemberDecorate %PointLights 0 Offset 0
//                OpMemberDecorate %PointLights 1 NonWritable
//                OpMemberDecorate %PointLights 1 Offset 4
//                OpMemberDecorate %PointLights 2 NonWritable
//                OpMemberDecorate %PointLights 2 Offset 8
//                OpMemberDecorate %PointLights 3 NonWritable
//                OpMemberDecorate %PointLights 3 Offset 12
//                OpMemberDecorate %PointLights 4 NonWritable
//                OpMemberDecorate %PointLights 4 Offset 16
//                OpDecorate %__6 NonWritable
//                OpDecorate %__6 Binding 2
//                OpDecorate %__6 DescriptorSet 0
//                OpDecorate %irradianceMap Binding 12
//                OpDecorate %irradianceMap DescriptorSet 0
//                OpDecorate %prefilterMap Binding 13
//                OpDecorate %prefilterMap DescriptorSet 0
//                OpDecorate %brdfLut Binding 14
//                OpDecorate %brdfLut DescriptorSet 0
//                OpDecorate %albedoMap Binding 7
//                OpDecorate %albedoMap DescriptorSet 0
//                OpDecorate %normalMap Binding 8
//                OpDecorate %normalMap DescriptorSet 0
//                OpDecorate %metallicMap Binding 9
//                OpDecorate %metallicMap DescriptorSet 0
//                OpDecorate %roughnessMap Binding 10
//                OpDecorate %roughnessMap DescriptorSet 0
//                OpDecorate %aoMap Binding 11
//                OpDecorate %aoMap DescriptorSet 0

//                ; Types, variables and constants
//        %void = OpTypeVoid
//           %3 = OpTypeFunction %void
//        %uint = OpTypeInt 32 0
//    %uint_128 = OpConstant %uint 128
//      %uint_1 = OpConstant %uint 1
//       %float = OpTypeFloat 32
//     %v4float = OpTypeVector %float 4
// %mat4v4float = OpTypeMatrix %v4float 4
// %_ptr_Function_mat4v4float = OpTypePointer Function %mat4v4float
// %_ptr_Function_v4float = OpTypePointer Function %v4float
//          %14 = OpTypeFunction %v4float %_ptr_Function_mat4v4float %_ptr_Function_v4float
//     %Meshlet = OpTypeStruct %uint %uint %uint %uint
// %_ptr_Function_Meshlet = OpTypePointer Function %Meshlet
//   %Meshlet_0 = OpTypeStruct %uint %uint %uint %uint
// %_runtimearr_Meshlet_0 = OpTypeRuntimeArray %Meshlet_0  ; ArrayStride 16
//    %Meshlets = OpTypeStruct %_runtimearr_Meshlet_0      ; Block
// %_ptr_StorageBuffer_Meshlets = OpTypePointer StorageBuffer %Meshlets
//           %_ = OpVariable %_ptr_StorageBuffer_Meshlets StorageBuffer    ; NonWritable, Binding 3, DescriptorSet 0
//         %int = OpTypeInt 32 1
//       %int_0 = OpConstant %int 0
//      %v3uint = OpTypeVector %uint 3
// %_ptr_Input_v3uint = OpTypePointer Input %v3uint
// %gl_WorkGroupID = OpVariable %_ptr_Input_v3uint Input   ; BuiltIn WorkgroupId
//      %uint_0 = OpConstant %uint 0
// %_ptr_Input_uint = OpTypePointer Input %uint
// %_ptr_StorageBuffer_Meshlet_0 = OpTypePointer StorageBuffer %Meshlet_0
//       %int_2 = OpConstant %int 2
// %_ptr_Function_uint = OpTypePointer Function %uint
//       %int_3 = OpConstant %int 3
// %_runtimearr_mat4v4float = OpTypeRuntimeArray %mat4v4float  ; ArrayStride 64
// %ModelMatrices = OpTypeStruct %_runtimearr_mat4v4float      ; Block
// %_ptr_StorageBuffer_ModelMatrices = OpTypePointer StorageBuffer %ModelMatrices
//         %__0 = OpVariable %_ptr_StorageBuffer_ModelMatrices StorageBuffer   ; NonWritable, Binding 1, DescriptorSet 0
//          %PC = OpTypeStruct %uint %uint %uint                               ; Block
// %_ptr_PushConstant_PC = OpTypePointer PushConstant %PC
//         %__1 = OpVariable %_ptr_PushConstant_PC PushConstant
//       %int_1 = OpConstant %int 1
// %_ptr_PushConstant_uint = OpTypePointer PushConstant %uint
// %_ptr_StorageBuffer_mat4v4float = OpTypePointer StorageBuffer %mat4v4float
// %CameraMatrices = OpTypeStruct %mat4v4float %mat4v4float
// %_ptr_Function_CameraMatrices = OpTypePointer Function %CameraMatrices
// %CameraMatrices_0 = OpTypeStruct %mat4v4float %mat4v4float
// %_runtimearr_CameraMatrices_0 = OpTypeRuntimeArray %CameraMatrices_0    ; ArrayStride 128
//     %Cameras = OpTypeStruct %_runtimearr_CameraMatrices_0               ; Block
// %_ptr_StorageBuffer_Cameras = OpTypePointer StorageBuffer %Cameras
//         %__2 = OpVariable %_ptr_StorageBuffer_Cameras StorageBuffer     ; NonWritable, Binding 0, DescriptorSet 0
// %_ptr_StorageBuffer_CameraMatrices_0 = OpTypePointer StorageBuffer %CameraMatrices_0
// %gl_LocalInvocationID = OpVariable %_ptr_Input_v3uint Input     ; BuiltIn LocalInvocationId
//        %bool = OpTypeBool
// %_runtimearr_uint = OpTypeRuntimeArray %uint        ; ArrayStride 4
// %MeshletVertices = OpTypeStruct %_runtimearr_uint   ; Block
// %_ptr_StorageBuffer_MeshletVertices = OpTypePointer StorageBuffer %MeshletVertices
//         %__3 = OpVariable %_ptr_StorageBuffer_MeshletVertices StorageBuffer     ; NonWritable, Binding 4, DescriptorSet 0
// %_ptr_StorageBuffer_uint = OpTypePointer StorageBuffer %uint
//     %v3float = OpTypeVector %float 3
//     %v2float = OpTypeVector %float 2
// %LoadedModelVertex = OpTypeStruct %v3float %float %v2float %v2float %v3float %float
// %_ptr_Function_LoadedModelVertex = OpTypePointer Function %LoadedModelVertex
// %LoadedModelVertex_0 = OpTypeStruct %v3float %float %v2float %v2float %v3float %float
// %_runtimearr_LoadedModelVertex_0 = OpTypeRuntimeArray %LoadedModelVertex_0  ; ArrayStride 48
//    %Vertices = OpTypeStruct %_runtimearr_LoadedModelVertex_0                ; Block
// %_ptr_StorageBuffer_Vertices = OpTypePointer StorageBuffer %Vertices
//         %__4 = OpVariable %_ptr_StorageBuffer_Vertices StorageBuffer    ; NonWritable, Binding 6, DescriptorSet 0
// %_ptr_StorageBuffer_LoadedModelVertex_0 = OpTypePointer StorageBuffer %LoadedModelVertex_0
// %_ptr_Function_v3float = OpTypePointer Function %v3float
//     %float_1 = OpConstant %float 1
// %_arr_float_uint_1 = OpTypeArray %float %uint_1
// %gl_MeshPerVertexEXT = OpTypeStruct %v4float %float %_arr_float_uint_1 %_arr_float_uint_1   ; Block
// %_arr_gl_MeshPerVertexEXT_uint_128 = OpTypeArray %gl_MeshPerVertexEXT %uint_128
// %_ptr_Output__arr_gl_MeshPerVertexEXT_uint_128 = OpTypePointer Output %_arr_gl_MeshPerVertexEXT_uint_128
// %gl_MeshVerticesEXT = OpVariable %_ptr_Output__arr_gl_MeshPerVertexEXT_uint_128 Output
// %_ptr_Output_v4float = OpTypePointer Output %v4float
// %_arr_v3float_uint_128 = OpTypeArray %v3float %uint_128
// %_ptr_Output__arr_v3float_uint_128 = OpTypePointer Output %_arr_v3float_uint_128
//     %vNormal = OpVariable %_ptr_Output__arr_v3float_uint_128 Output     ; Location 0
//       %int_4 = OpConstant %int 4
// %_ptr_Output_v3float = OpTypePointer Output %v3float
// %_arr_v2float_uint_128 = OpTypeArray %v2float %uint_128
// %_ptr_Output__arr_v2float_uint_128 = OpTypePointer Output %_arr_v2float_uint_128
//         %vUv = OpVariable %_ptr_Output__arr_v2float_uint_128 Output     ; Location 1
// %_ptr_Function_v2float = OpTypePointer Function %v2float
// %_ptr_Output_v2float = OpTypePointer Output %v2float
// %vWorldPosition = OpVariable %_ptr_Output__arr_v3float_uint_128 Output  ; Location 2
//      %uint_3 = OpConstant %uint 3
// %_arr_v3uint_uint_128 = OpTypeArray %v3uint %uint_128
// %_ptr_Output__arr_v3uint_uint_128 = OpTypePointer Output %_arr_v3uint_uint_128
// %gl_PrimitiveTriangleIndicesEXT = OpVariable %_ptr_Output__arr_v3uint_uint_128 Output   ; BuiltIn PrimitiveTriangleIndicesEXT
//       %uchar = OpTypeInt 8 0
// %_runtimearr_uchar = OpTypeRuntimeArray %uchar      ; ArrayStride 1
// %MeshletTriangles = OpTypeStruct %_runtimearr_uchar     ; Block
// %_ptr_StorageBuffer_MeshletTriangles = OpTypePointer StorageBuffer %MeshletTriangles
//         %__5 = OpVariable %_ptr_StorageBuffer_MeshletTriangles StorageBuffer    ; NonWritable, Binding 5, DescriptorSet 0
// %_ptr_StorageBuffer_uchar = OpTypePointer StorageBuffer %uchar
//      %uint_2 = OpConstant %uint 2
// %_ptr_Output_v3uint = OpTypePointer Output %v3uint
//      %uint_4 = OpConstant %uint 4
//      %uint_5 = OpConstant %uint 5
//      %uint_6 = OpConstant %uint 6
//     %uint_64 = OpConstant %uint 64
//      %uint_7 = OpConstant %uint 7
//      %uint_8 = OpConstant %uint 8
//      %uint_9 = OpConstant %uint 9
//     %uint_10 = OpConstant %uint 10
//     %uint_11 = OpConstant %uint 11
//     %uint_12 = OpConstant %uint 12
//     %uint_13 = OpConstant %uint 13
//     %uint_14 = OpConstant %uint 14
// %float_3_14159274 = OpConstant %float 3.14159274
// %float_0_0174532924 = OpConstant %float 0.0174532924
// %float_57_2957802 = OpConstant %float 57.2957802
//  %PointLight = OpTypeStruct %v3float %float %v3float %float
// %_runtimearr_PointLight = OpTypeRuntimeArray %PointLight    ; ArrayStride 32
// %PointLights = OpTypeStruct %uint %uint %uint %uint %_runtimearr_PointLight     ; Block
// %_ptr_StorageBuffer_PointLights = OpTypePointer StorageBuffer %PointLights
//         %__6 = OpVariable %_ptr_StorageBuffer_PointLights StorageBuffer     ; NonWritable, Binding 2, DescriptorSet 0
//         %237 = OpTypeImage %float 2D 0 0 0 1 Unknown
//         %238 = OpTypeSampledImage %237
// %_ptr_UniformConstant_238 = OpTypePointer UniformConstant %238
// %irradianceMap = OpVariable %_ptr_UniformConstant_238 UniformConstant   ; Binding 12, DescriptorSet 0
// %prefilterMap = OpVariable %_ptr_UniformConstant_238 UniformConstant    ; Binding 13, DescriptorSet 0
//     %brdfLut = OpVariable %_ptr_UniformConstant_238 UniformConstant     ; Binding 14, DescriptorSet 0
//   %albedoMap = OpVariable %_ptr_UniformConstant_238 UniformConstant     ; Binding 7, DescriptorSet 0
//   %normalMap = OpVariable %_ptr_UniformConstant_238 UniformConstant     ; Binding 8, DescriptorSet 0
// %metallicMap = OpVariable %_ptr_UniformConstant_238 UniformConstant     ; Binding 9, DescriptorSet 0
// %roughnessMap = OpVariable %_ptr_UniformConstant_238 UniformConstant    ; Binding 10, DescriptorSet 0
//       %aoMap = OpVariable %_ptr_UniformConstant_238 UniformConstant     ; Binding 11, DescriptorSet 0
//         %248 = OpConstantComposite %v3uint %uint_128 %uint_1 %uint_1

//                ; Function ApilaMS
//     %ApilaMS = OpFunction %void None %3
//           %5 = OpLabel
//     %meshlet = OpVariable %_ptr_Function_Meshlet Function
//       %model = OpVariable %_ptr_Function_mat4v4float Function
//      %camera = OpVariable %_ptr_Function_CameraMatrices Function
// %vertexIndex = OpVariable %_ptr_Function_uint Function
//      %vertex = OpVariable %_ptr_Function_LoadedModelVertex Function
// %worldPosition = OpVariable %_ptr_Function_v4float Function
//       %param = OpVariable %_ptr_Function_mat4v4float Function
//     %param_0 = OpVariable %_ptr_Function_v4float Function
//      %offset = OpVariable %_ptr_Function_uint Function
//          %39 = OpAccessChain %_ptr_Input_uint %gl_WorkGroupID %uint_0
//          %40 = OpLoad %uint %39
//          %42 = OpAccessChain %_ptr_StorageBuffer_Meshlet_0 %_ %int_0 %40
//          %43 = OpLoad %Meshlet_0 %42
//          %44 = OpCopyLogical %Meshlet %43
//                OpStore %meshlet %44
//          %47 = OpAccessChain %_ptr_Function_uint %meshlet %int_2
//          %48 = OpLoad %uint %47
//          %50 = OpAccessChain %_ptr_Function_uint %meshlet %int_3
//          %51 = OpLoad %uint %50
//                OpSetMeshOutputsEXT %48 %51
//          %62 = OpAccessChain %_ptr_PushConstant_uint %__1 %int_1
//          %63 = OpLoad %uint %62
//          %65 = OpAccessChain %_ptr_StorageBuffer_mat4v4float %__0 %int_0 %63
//          %66 = OpLoad %mat4v4float %65
//                OpStore %model %66
//          %75 = OpAccessChain %_ptr_PushConstant_uint %__1 %int_0
//          %76 = OpLoad %uint %75
//          %78 = OpAccessChain %_ptr_StorageBuffer_CameraMatrices_0 %__2 %int_0 %76
//          %79 = OpLoad %CameraMatrices_0 %78
//          %80 = OpCopyLogical %CameraMatrices %79
//                OpStore %camera %80
//          %82 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//          %83 = OpLoad %uint %82
//          %84 = OpAccessChain %_ptr_Function_uint %meshlet %int_2
//          %85 = OpLoad %uint %84
//          %87 = OpULessThan %bool %83 %85
//                OpSelectionMerge %89 None
//                OpBranchConditional %87 %88 %89
//          %88 = OpLabel
//          %95 = OpAccessChain %_ptr_Function_uint %meshlet %int_0
//          %96 = OpLoad %uint %95
//          %97 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//          %98 = OpLoad %uint %97
//          %99 = OpIAdd %uint %96 %98
//         %101 = OpAccessChain %_ptr_StorageBuffer_uint %__3 %int_0 %99
//         %102 = OpLoad %uint %101
//                OpStore %vertexIndex %102
//         %113 = OpLoad %uint %vertexIndex
//         %115 = OpAccessChain %_ptr_StorageBuffer_LoadedModelVertex_0 %__4 %int_0 %113
//         %116 = OpLoad %LoadedModelVertex_0 %115
//         %117 = OpCopyLogical %LoadedModelVertex %116
//                OpStore %vertex %117
//         %119 = OpLoad %mat4v4float %model
//         %121 = OpAccessChain %_ptr_Function_v3float %vertex %int_0
//         %122 = OpLoad %v3float %121
//         %124 = OpCompositeExtract %float %122 0
//         %125 = OpCompositeExtract %float %122 1
//         %126 = OpCompositeExtract %float %122 2
//         %127 = OpCompositeConstruct %v4float %124 %125 %126 %float_1
//         %128 = OpMatrixTimesVector %v4float %119 %127
//                OpStore %worldPosition %128
//         %134 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %135 = OpLoad %uint %134
//         %136 = OpAccessChain %_ptr_Function_mat4v4float %camera %int_1
//         %137 = OpLoad %mat4v4float %136
//         %138 = OpAccessChain %_ptr_Function_mat4v4float %camera %int_0
//         %139 = OpLoad %mat4v4float %138
//         %140 = OpMatrixTimesMatrix %mat4v4float %137 %139
//                OpStore %param %140
//         %143 = OpLoad %v4float %worldPosition
//                OpStore %param_0 %143
//         %144 = OpFunctionCall %v4float %TransformPosition_mf44_vf4_ %param %param_0
//         %146 = OpAccessChain %_ptr_Output_v4float %gl_MeshVerticesEXT %135 %int_0
//                OpStore %146 %144
//         %150 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %151 = OpLoad %uint %150
//         %153 = OpAccessChain %_ptr_Function_v3float %vertex %int_4
//         %154 = OpLoad %v3float %153
//         %156 = OpAccessChain %_ptr_Output_v3float %vNormal %151
//                OpStore %156 %154
//         %160 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %161 = OpLoad %uint %160
//         %163 = OpAccessChain %_ptr_Function_v2float %vertex %int_2
//         %164 = OpLoad %v2float %163
//         %166 = OpAccessChain %_ptr_Output_v2float %vUv %161
//                OpStore %166 %164
//         %168 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %169 = OpLoad %uint %168
//         %170 = OpLoad %v4float %worldPosition
//         %171 = OpVectorShuffle %v3float %170 %170 0 1 2
//         %172 = OpAccessChain %_ptr_Output_v3float %vWorldPosition %169
//                OpStore %172 %171
//                OpBranch %89
//          %89 = OpLabel
//         %173 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %174 = OpLoad %uint %173
//         %175 = OpAccessChain %_ptr_Function_uint %meshlet %int_3
//         %176 = OpLoad %uint %175
//         %177 = OpULessThan %bool %174 %176
//                OpSelectionMerge %179 None
//                OpBranchConditional %177 %178 %179
//         %178 = OpLabel
//         %181 = OpAccessChain %_ptr_Function_uint %meshlet %int_1
//         %182 = OpLoad %uint %181
//         %183 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %184 = OpLoad %uint %183
//         %186 = OpIMul %uint %184 %uint_3
//         %187 = OpIAdd %uint %182 %186
//                OpStore %offset %187
//         %191 = OpAccessChain %_ptr_Input_uint %gl_LocalInvocationID %uint_0
//         %192 = OpLoad %uint %191
//         %198 = OpLoad %uint %offset
//         %200 = OpAccessChain %_ptr_StorageBuffer_uchar %__5 %int_0 %198
//         %201 = OpLoad %uchar %200
//         %202 = OpUConvert %uint %201
//         %203 = OpLoad %uint %offset
//         %204 = OpIAdd %uint %203 %uint_1
//         %205 = OpAccessChain %_ptr_StorageBuffer_uchar %__5 %int_0 %204
//         %206 = OpLoad %uchar %205
//         %207 = OpUConvert %uint %206
//         %208 = OpLoad %uint %offset
//         %210 = OpIAdd %uint %208 %uint_2
//         %211 = OpAccessChain %_ptr_StorageBuffer_uchar %__5 %int_0 %210
//         %212 = OpLoad %uchar %211
//         %213 = OpUConvert %uint %212
//         %214 = OpCompositeConstruct %v3uint %202 %207 %213
//         %216 = OpAccessChain %_ptr_Output_v3uint %gl_PrimitiveTriangleIndicesEXT %192
//                OpStore %216 %214
//                OpBranch %179
//         %179 = OpLabel
//                OpReturn
//                OpFunctionEnd

//                ; Function TransformPosition_mf44_vf4_
// %TransformPosition_mf44_vf4_ = OpFunction %v4float None %14
//         %mvp = OpFunctionParameter %_ptr_Function_mat4v4float
//    %position = OpFunctionParameter %_ptr_Function_v4float
//          %18 = OpLabel
//          %19 = OpLoad %mat4v4float %mvp
//          %20 = OpLoad %v4float %position
//          %21 = OpMatrixTimesVector %v4float %19 %20
//                OpReturnValue %21
//                OpFunctionEnd





// ; SPIR-V
// ; Version: 1.6
// ; Generator: Khronos Glslang Reference Front End; 11
// ; Bound: 645
// ; Schema: 0
//                OpCapability Shader
//                OpCapability StorageBuffer8BitAccess
//           %1 = OpExtInstImport "GLSL.std.450"
//                OpMemoryModel Logical GLSL450
//                OpEntryPoint Fragment %ApilaFS "ApilaFS" %albedoMap %vUv %metallicMap %roughnessMap %aoMap %_ %__0 %normalMap_0 %vWorldPosition %vNormal %__1 %irradianceMap %prefilterMap %brdfLut %fragColor %__2 %__3 %__4 %__5 %__6
//                OpExecutionMode %ApilaFS OriginUpperLeft

//                ; Debug Information
//                OpSource GLSL 460
//                OpSourceExtension "GL_EXT_debug_printf"
//                OpSourceExtension "GL_EXT_mesh_shader"
//                OpSourceExtension "GL_EXT_shader_8bit_storage"
//                OpSourceExtension "GL_GOOGLE_cpp_style_line_directive"
//                OpSourceExtension "GL_GOOGLE_include_directive"
//                OpName %ApilaFS "ApilaFS"            ; id %4
//                OpName %GetCameraPositionFromViewMatrix_mf44_ "GetCameraPositionFromViewMatrix(mf44;"    ; id %13
//                OpName %view "view"                                                                      ; id %12
//                OpName %DistributionGGX_vf3_vf3_f1_ "DistributionGGX(vf3;vf3;f1;"                        ; id %21
//                OpName %N "N"                                                                            ; id %18
//                OpName %H "H"                                                                            ; id %19
//                OpName %roughness "roughness"                                                            ; id %20
//                OpName %GeometrySchlickGGXDirect_f1_f1_ "GeometrySchlickGGXDirect(f1;f1;"                ; id %26
//                OpName %NdotV "NdotV"                                                                    ; id %24
//                OpName %roughness_0 "roughness"                                                          ; id %25
//                OpName %GeometrySmithDirect_vf3_vf3_vf3_f1_ "GeometrySmithDirect(vf3;vf3;vf3;f1;"        ; id %33
//                OpName %N_0 "N"                                                                          ; id %29
//                OpName %V "V"                                                                            ; id %30
//                OpName %L "L"                                                                            ; id %31
//                OpName %roughness_1 "roughness"                                                          ; id %32
//                OpName %FresnelSchlick_f1_vf3_ "FresnelSchlick(f1;vf3;"                                  ; id %38
//                OpName %cosTheta "cosTheta"                                                              ; id %36
//                OpName %F0 "F0"                                                                          ; id %37
//                OpName %FresnelSchlickRoughness_f1_vf3_f1_ "FresnelSchlickRoughness(f1;vf3;f1;"          ; id %44
//                OpName %cosTheta_0 "cosTheta"                                                            ; id %41
//                OpName %F0_0 "F0"                                                                        ; id %42
//                OpName %roughness_2 "roughness"                                                          ; id %43
//                OpName %SampleSphericalMap_vf3_ "SampleSphericalMap(vf3;"                                ; id %49
//                OpName %v "v"                                                                            ; id %48
//                OpName %DirectionToEquirectangularUv_vf3_ "DirectionToEquirectangularUv(vf3;"            ; id %52
//                OpName %direction "direction"                                                            ; id %51
//                OpName %GetNormalFromMap_s21_vf2_vf3_vf3_ "GetNormalFromMap(s21;vf2;vf3;vf3;"            ; id %63
//                OpName %normalMap "normalMap"                                                            ; id %59
//                OpName %uv "uv"                                                                          ; id %60
//                OpName %worldPosition "worldPosition"                                                    ; id %61
//                OpName %vertexNormal "vertexNormal"                                                      ; id %62
//                OpName %a "a"                                                                            ; id %73
//                OpName %a2 "a2"                                                                          ; id %77
//                OpName %NdotH "NdotH"                                                                    ; id %81
//                OpName %NdotH2 "NdotH2"                                                                  ; id %87
//                OpName %num "num"                                                                        ; id %91
//                OpName %denom "denom"                                                                    ; id %93
//                OpName %r "r"                                                                            ; id %110
//                OpName %k "k"                                                                            ; id %113
//                OpName %num_0 "num"                                                                      ; id %119
//                OpName %denom_0 "denom"                                                                  ; id %121
//                OpName %NdotV_0 "NdotV"                                                                  ; id %133
//                OpName %NdotL "NdotL"                                                                    ; id %138
//                OpName %ggx2 "ggx2"                                                                      ; id %143
//                OpName %param "param"                                                                    ; id %144
//                OpName %param_0 "param"                                                                  ; id %146
//                OpName %ggx1 "ggx1"                                                                      ; id %149
//                OpName %param_1 "param"                                                                  ; id %150
//                OpName %param_2 "param"                                                                  ; id %152
//                OpName %invAtan "invAtan"                                                                ; id %191
//                OpName %uv_0 "uv"                                                                        ; id %195
//                OpName %param_3 "param"                                                                  ; id %219
//                OpName %tangentNormal "tangentNormal"                                                    ; id %224
//                OpName %Q1 "Q1"                                                                          ; id %233
//                OpName %Q2 "Q2"                                                                          ; id %236
//                OpName %st1 "st1"                                                                        ; id %239
//                OpName %st2 "st2"                                                                        ; id %242
//                OpName %N_1 "N"                                                                          ; id %245
//                OpName %T "T"                                                                            ; id %248
//                OpName %B "B"                                                                            ; id %259
//                OpName %TBN "TBN"                                                                        ; id %267
//                OpName %albedo "albedo"                                                                  ; id %290
//                OpName %albedoMap "albedoMap"                                                            ; id %291
//                OpName %vUv "vUv"                                                                        ; id %294
//                OpName %metallic "metallic"                                                              ; id %301
//                OpName %metallicMap "metallicMap"                                                        ; id %302
//                OpName %roughness_3 "roughness"                                                          ; id %307
//                OpName %roughnessMap "roughnessMap"                                                      ; id %308
//                OpName %ao "ao"                                                                          ; id %313
//                OpName %aoMap "aoMap"                                                                    ; id %314
//                OpName %CameraMatrices "CameraMatrices"                                                  ; id %319
//                OpMemberName %CameraMatrices 0 "view"
//                OpMemberName %CameraMatrices 1 "projection"
//                OpName %camera "camera"              ; id %321
//                OpName %CameraMatrices_0 "CameraMatrices"    ; id %322
//                OpMemberName %CameraMatrices_0 0 "view"
//                OpMemberName %CameraMatrices_0 1 "projection"
//                OpName %Cameras "Cameras"            ; id %324
//                OpMemberName %Cameras 0 "cameraMatrices"
//                OpName %_ ""                         ; id %326
//                OpName %PC "PC"                      ; id %328
//                OpMemberName %PC 0 "cameraMatrixIdx"
//                OpMemberName %PC 1 "modelMatrixIdx"
//                OpMemberName %PC 2 "prefilterMapMipLevels"
//                OpName %__0 ""                       ; id %330
//                OpName %cameraPosition "cameraPosition"  ; id %338
//                OpName %param_4 "param"                  ; id %339
//                OpName %N_2 "N"                          ; id %343
//                OpName %normalMap_0 "normalMap"          ; id %344
//                OpName %vWorldPosition "vWorldPosition"  ; id %346
//                OpName %vNormal "vNormal"                ; id %347
//                OpName %param_5 "param"                  ; id %348
//                OpName %param_6 "param"                  ; id %350
//                OpName %param_7 "param"                  ; id %352
//                OpName %V_0 "V"                          ; id %355
//                OpName %R "R"                            ; id %360
//                OpName %F0_1 "F0"                        ; id %365
//                OpName %Lo "Lo"                          ; id %373
//                OpName %i "i"                            ; id %376
//                OpName %PointLight "PointLight"          ; id %384
//                OpMemberName %PointLight 0 "position"
//                OpMemberName %PointLight 1 "radius"
//                OpMemberName %PointLight 2 "color"
//                OpMemberName %PointLight 3 "intensity"
//                OpName %PointLights "PointLights"    ; id %386
//                OpMemberName %PointLights 0 "pointLightCount"
//                OpMemberName %PointLights 1 "padding0"
//                OpMemberName %PointLights 2 "padding1"
//                OpMemberName %PointLights 3 "padding2"
//                OpMemberName %PointLights 4 "pointLights"
//                OpName %__1 ""                       ; id %388
//                OpName %PointLight_0 "PointLight"    ; id %394
//                OpMemberName %PointLight_0 0 "position"
//                OpMemberName %PointLight_0 1 "radius"
//                OpMemberName %PointLight_0 2 "color"
//                OpMemberName %PointLight_0 3 "intensity"
//                OpName %pointLight "pointLight"      ; id %396
//                OpName %L_0 "L"                      ; id %403
//                OpName %H_0 "H"                      ; id %409
//                OpName %distance "distance"          ; id %414
//                OpName %attenuation "attenuation"    ; id %420
//                OpName %radiance "radiance"          ; id %425
//                OpName %NDF "NDF"                    ; id %431
//                OpName %param_8 "param"              ; id %432
//                OpName %param_9 "param"              ; id %434
//                OpName %param_10 "param"             ; id %436
//                OpName %G "G"                        ; id %439
//                OpName %param_11 "param"             ; id %440
//                OpName %param_12 "param"             ; id %442
//                OpName %param_13 "param"             ; id %444
//                OpName %param_14 "param"             ; id %446
//                OpName %F "F"                        ; id %449
//                OpName %param_15 "param"             ; id %454
//                OpName %param_16 "param"             ; id %455
//                OpName %numerator "numerator"        ; id %458
//                OpName %denominator "denominator"    ; id %464
//                OpName %specular "specular"          ; id %478
//                OpName %kS "kS"                      ; id %483
//                OpName %kD "kD"                      ; id %485
//                OpName %NdotL_0 "NdotL"              ; id %493
//                OpName %F_0 "F"                      ; id %514
//                OpName %param_17 "param"             ; id %519
//                OpName %param_18 "param"             ; id %520
//                OpName %param_19 "param"             ; id %522
//                OpName %kS_0 "kS"                    ; id %525
//                OpName %kD_0 "kD"                    ; id %527
//                OpName %irradiance "irradiance"      ; id %535
//                OpName %irradianceMap "irradianceMap"    ; id %536
//                OpName %param_20 "param"                 ; id %538
//                OpName %diffuse "diffuse"                ; id %543
//                OpName %prefilteredColor "prefilteredColor"  ; id %547
//                OpName %prefilterMap "prefilterMap"          ; id %548
//                OpName %param_21 "param"                     ; id %550
//                OpName %brdf "brdf"                          ; id %561
//                OpName %brdfLut "brdfLut"                    ; id %562
//                OpName %specular_0 "specular"                ; id %572
//                OpName %ambient "ambient"                    ; id %583
//                OpName %color "color"                        ; id %591
//                OpName %fragColor "fragColor"                ; id %600
//                OpName %Meshlet "Meshlet"                    ; id %622
//                OpMemberName %Meshlet 0 "vertexOffset"
//                OpMemberName %Meshlet 1 "triangleOffset"
//                OpMemberName %Meshlet 2 "vertexCount"
//                OpMemberName %Meshlet 3 "triangleCount"
//                OpName %Meshlets "Meshlets"          ; id %624
//                OpMemberName %Meshlets 0 "meshlets"
//                OpName %__2 ""                       ; id %626
//                OpName %MeshletVertices "MeshletVertices"    ; id %628
//                OpMemberName %MeshletVertices 0 "meshletVertices"
//                OpName %__3 ""                       ; id %630
//                OpName %MeshletTriangles "MeshletTriangles"  ; id %633
//                OpMemberName %MeshletTriangles 0 "meshletTriangles"
//                OpName %__4 ""                       ; id %635
//                OpName %LoadedModelVertex "LoadedModelVertex"    ; id %636
//                OpMemberName %LoadedModelVertex 0 "position"
//                OpMemberName %LoadedModelVertex 1 "padding0"
//                OpMemberName %LoadedModelVertex 2 "uv"
//                OpMemberName %LoadedModelVertex 3 "padding1"
//                OpMemberName %LoadedModelVertex 4 "normal"
//                OpMemberName %LoadedModelVertex 5 "padding2"
//                OpName %Vertices "Vertices"          ; id %638
//                OpMemberName %Vertices 0 "vertices"
//                OpName %__5 ""                       ; id %640
//                OpName %ModelMatrices "ModelMatrices"    ; id %642
//                OpMemberName %ModelMatrices 0 "modelMatrices"
//                OpName %__6 ""                       ; id %644

//                ; Annotations
//                OpDecorate %albedoMap Binding 7
//                OpDecorate %albedoMap DescriptorSet 0
//                OpDecorate %vUv Location 1
//                OpDecorate %metallicMap Binding 9
//                OpDecorate %metallicMap DescriptorSet 0
//                OpDecorate %roughnessMap Binding 10
//                OpDecorate %roughnessMap DescriptorSet 0
//                OpDecorate %aoMap Binding 11
//                OpDecorate %aoMap DescriptorSet 0
//                OpMemberDecorate %CameraMatrices_0 0 ColMajor
//                OpMemberDecorate %CameraMatrices_0 0 MatrixStride 16
//                OpMemberDecorate %CameraMatrices_0 0 Offset 0
//                OpMemberDecorate %CameraMatrices_0 1 ColMajor
//                OpMemberDecorate %CameraMatrices_0 1 MatrixStride 16
//                OpMemberDecorate %CameraMatrices_0 1 Offset 64
//                OpDecorate %_runtimearr_CameraMatrices_0 ArrayStride 128
//                OpDecorate %Cameras Block
//                OpMemberDecorate %Cameras 0 NonWritable
//                OpMemberDecorate %Cameras 0 Offset 0
//                OpDecorate %_ NonWritable
//                OpDecorate %_ Binding 0
//                OpDecorate %_ DescriptorSet 0
//                OpDecorate %PC Block
//                OpMemberDecorate %PC 0 Offset 0
//                OpMemberDecorate %PC 1 Offset 4
//                OpMemberDecorate %PC 2 Offset 8
//                OpDecorate %normalMap_0 Binding 8
//                OpDecorate %normalMap_0 DescriptorSet 0
//                OpDecorate %vWorldPosition Location 2
//                OpDecorate %vNormal Location 0
//                OpMemberDecorate %PointLight 0 Offset 0
//                OpMemberDecorate %PointLight 1 Offset 12
//                OpMemberDecorate %PointLight 2 Offset 16
//                OpMemberDecorate %PointLight 3 Offset 28
//                OpDecorate %_runtimearr_PointLight ArrayStride 32
//                OpDecorate %PointLights Block
//                OpMemberDecorate %PointLights 0 NonWritable
//                OpMemberDecorate %PointLights 0 Offset 0
//                OpMemberDecorate %PointLights 1 NonWritable
//                OpMemberDecorate %PointLights 1 Offset 4
//                OpMemberDecorate %PointLights 2 NonWritable
//                OpMemberDecorate %PointLights 2 Offset 8
//                OpMemberDecorate %PointLights 3 NonWritable
//                OpMemberDecorate %PointLights 3 Offset 12
//                OpMemberDecorate %PointLights 4 NonWritable
//                OpMemberDecorate %PointLights 4 Offset 16
//                OpDecorate %__1 NonWritable
//                OpDecorate %__1 Binding 2
//                OpDecorate %__1 DescriptorSet 0
//                OpDecorate %irradianceMap Binding 12
//                OpDecorate %irradianceMap DescriptorSet 0
//                OpDecorate %prefilterMap Binding 13
//                OpDecorate %prefilterMap DescriptorSet 0
//                OpDecorate %brdfLut Binding 14
//                OpDecorate %brdfLut DescriptorSet 0
//                OpDecorate %fragColor Location 0
//                OpMemberDecorate %Meshlet 0 Offset 0
//                OpMemberDecorate %Meshlet 1 Offset 4
//                OpMemberDecorate %Meshlet 2 Offset 8
//                OpMemberDecorate %Meshlet 3 Offset 12
//                OpDecorate %_runtimearr_Meshlet ArrayStride 16
//                OpDecorate %Meshlets Block
//                OpMemberDecorate %Meshlets 0 NonWritable
//                OpMemberDecorate %Meshlets 0 Offset 0
//                OpDecorate %__2 NonWritable
//                OpDecorate %__2 Binding 3
//                OpDecorate %__2 DescriptorSet 0
//                OpDecorate %_runtimearr_uint ArrayStride 4
//                OpDecorate %MeshletVertices Block
//                OpMemberDecorate %MeshletVertices 0 NonWritable
//                OpMemberDecorate %MeshletVertices 0 Offset 0
//                OpDecorate %__3 NonWritable
//                OpDecorate %__3 Binding 4
//                OpDecorate %__3 DescriptorSet 0
//                OpDecorate %_runtimearr_uchar ArrayStride 1
//                OpDecorate %MeshletTriangles Block
//                OpMemberDecorate %MeshletTriangles 0 NonWritable
//                OpMemberDecorate %MeshletTriangles 0 Offset 0
//                OpDecorate %__4 NonWritable
//                OpDecorate %__4 Binding 5
//                OpDecorate %__4 DescriptorSet 0
//                OpMemberDecorate %LoadedModelVertex 0 Offset 0
//                OpMemberDecorate %LoadedModelVertex 1 Offset 12
//                OpMemberDecorate %LoadedModelVertex 2 Offset 16
//                OpMemberDecorate %LoadedModelVertex 3 Offset 24
//                OpMemberDecorate %LoadedModelVertex 4 Offset 32
//                OpMemberDecorate %LoadedModelVertex 5 Offset 44
//                OpDecorate %_runtimearr_LoadedModelVertex ArrayStride 48
//                OpDecorate %Vertices Block
//                OpMemberDecorate %Vertices 0 NonWritable
//                OpMemberDecorate %Vertices 0 Offset 0
//                OpDecorate %__5 NonWritable
//                OpDecorate %__5 Binding 6
//                OpDecorate %__5 DescriptorSet 0
//                OpDecorate %_runtimearr_mat4v4float ArrayStride 64
//                OpDecorate %ModelMatrices Block
//                OpMemberDecorate %ModelMatrices 0 ColMajor
//                OpMemberDecorate %ModelMatrices 0 MatrixStride 16
//                OpMemberDecorate %ModelMatrices 0 NonWritable
//                OpMemberDecorate %ModelMatrices 0 Offset 0
//                OpDecorate %__6 NonWritable
//                OpDecorate %__6 Binding 1
//                OpDecorate %__6 DescriptorSet 0

//                ; Types, variables and constants
//        %void = OpTypeVoid
//           %3 = OpTypeFunction %void
//       %float = OpTypeFloat 32
//     %v4float = OpTypeVector %float 4
// %mat4v4float = OpTypeMatrix %v4float 4
// %_ptr_Function_mat4v4float = OpTypePointer Function %mat4v4float
//     %v3float = OpTypeVector %float 3
//          %11 = OpTypeFunction %v3float %_ptr_Function_mat4v4float
// %_ptr_Function_v3float = OpTypePointer Function %v3float
// %_ptr_Function_float = OpTypePointer Function %float
//          %17 = OpTypeFunction %float %_ptr_Function_v3float %_ptr_Function_v3float %_ptr_Function_float
//          %23 = OpTypeFunction %float %_ptr_Function_float %_ptr_Function_float
//          %28 = OpTypeFunction %float %_ptr_Function_v3float %_ptr_Function_v3float %_ptr_Function_v3float %_ptr_Function_float
//          %35 = OpTypeFunction %v3float %_ptr_Function_float %_ptr_Function_v3float
//          %40 = OpTypeFunction %v3float %_ptr_Function_float %_ptr_Function_v3float %_ptr_Function_float
//     %v2float = OpTypeVector %float 2
//          %47 = OpTypeFunction %v2float %_ptr_Function_v3float
//          %54 = OpTypeImage %float 2D 0 0 0 1 Unknown
//          %55 = OpTypeSampledImage %54
// %_ptr_UniformConstant_55 = OpTypePointer UniformConstant %55
// %_ptr_Function_v2float = OpTypePointer Function %v2float
//          %58 = OpTypeFunction %v3float %_ptr_UniformConstant_55 %_ptr_Function_v2float %_ptr_Function_v3float %_ptr_Function_v3float
//         %int = OpTypeInt 32 1
//       %int_3 = OpConstant %int 3
//     %float_0 = OpConstant %float 0
//     %float_1 = OpConstant %float 1
// %float_3_14159274 = OpConstant %float 3.14159274
//     %float_8 = OpConstant %float 8
//     %float_5 = OpConstant %float 5
// %float_0_159099996 = OpConstant %float 0.159099996
// %float_0_318300009 = OpConstant %float 0.318300009
//         %194 = OpConstantComposite %v2float %float_0_159099996 %float_0_318300009
//        %uint = OpTypeInt 32 0
//      %uint_2 = OpConstant %uint 2
//      %uint_0 = OpConstant %uint 0
//      %uint_1 = OpConstant %uint 1
//   %float_0_5 = OpConstant %float 0.5
//     %float_2 = OpConstant %float 2
// %mat3v3float = OpTypeMatrix %v3float 3
// %_ptr_Function_mat3v3float = OpTypePointer Function %mat3v3float
//   %albedoMap = OpVariable %_ptr_UniformConstant_55 UniformConstant  ; Binding 7, DescriptorSet 0
// %_ptr_Input_v2float = OpTypePointer Input %v2float
//         %vUv = OpVariable %_ptr_Input_v2float Input     ; Location 1
// %float_2_20000005 = OpConstant %float 2.20000005
//         %299 = OpConstantComposite %v3float %float_2_20000005 %float_2_20000005 %float_2_20000005
// %metallicMap = OpVariable %_ptr_UniformConstant_55 UniformConstant  ; Binding 9, DescriptorSet 0
// %roughnessMap = OpVariable %_ptr_UniformConstant_55 UniformConstant     ; Binding 10, DescriptorSet 0
//       %aoMap = OpVariable %_ptr_UniformConstant_55 UniformConstant      ; Binding 11, DescriptorSet 0
// %CameraMatrices = OpTypeStruct %mat4v4float %mat4v4float
// %_ptr_Function_CameraMatrices = OpTypePointer Function %CameraMatrices
// %CameraMatrices_0 = OpTypeStruct %mat4v4float %mat4v4float
// %_runtimearr_CameraMatrices_0 = OpTypeRuntimeArray %CameraMatrices_0    ; ArrayStride 128
//     %Cameras = OpTypeStruct %_runtimearr_CameraMatrices_0               ; Block
// %_ptr_StorageBuffer_Cameras = OpTypePointer StorageBuffer %Cameras
//           %_ = OpVariable %_ptr_StorageBuffer_Cameras StorageBuffer     ; NonWritable, Binding 0, DescriptorSet 0
//       %int_0 = OpConstant %int 0
//          %PC = OpTypeStruct %uint %uint %uint       ; Block
// %_ptr_PushConstant_PC = OpTypePointer PushConstant %PC
//         %__0 = OpVariable %_ptr_PushConstant_PC PushConstant
// %_ptr_PushConstant_uint = OpTypePointer PushConstant %uint
// %_ptr_StorageBuffer_CameraMatrices_0 = OpTypePointer StorageBuffer %CameraMatrices_0
// %normalMap_0 = OpVariable %_ptr_UniformConstant_55 UniformConstant  ; Binding 8, DescriptorSet 0
// %_ptr_Input_v3float = OpTypePointer Input %v3float
// %vWorldPosition = OpVariable %_ptr_Input_v3float Input  ; Location 2
//     %vNormal = OpVariable %_ptr_Input_v3float Input     ; Location 0
// %float_0_0399999991 = OpConstant %float 0.0399999991
//         %367 = OpConstantComposite %v3float %float_0_0399999991 %float_0_0399999991 %float_0_0399999991
//         %374 = OpConstantComposite %v3float %float_0 %float_0 %float_0
// %_ptr_Function_int = OpTypePointer Function %int
//  %PointLight = OpTypeStruct %v3float %float %v3float %float
// %_runtimearr_PointLight = OpTypeRuntimeArray %PointLight    ; ArrayStride 32
// %PointLights = OpTypeStruct %uint %uint %uint %uint %_runtimearr_PointLight     ; Block
// %_ptr_StorageBuffer_PointLights = OpTypePointer StorageBuffer %PointLights
//         %__1 = OpVariable %_ptr_StorageBuffer_PointLights StorageBuffer     ; NonWritable, Binding 2, DescriptorSet 0
// %_ptr_StorageBuffer_uint = OpTypePointer StorageBuffer %uint
//        %bool = OpTypeBool
// %PointLight_0 = OpTypeStruct %v3float %float %v3float %float
// %_ptr_Function_PointLight_0 = OpTypePointer Function %PointLight_0
//       %int_4 = OpConstant %int 4
// %_ptr_StorageBuffer_PointLight = OpTypePointer StorageBuffer %PointLight
//       %int_2 = OpConstant %int 2
//     %float_4 = OpConstant %float 4
// %float_9_99999975en05 = OpConstant %float 9.99999975e-05
//         %486 = OpConstantComposite %v3float %float_1 %float_1 %float_1
//       %int_1 = OpConstant %int 1
// %irradianceMap = OpVariable %_ptr_UniformConstant_55 UniformConstant    ; Binding 12, DescriptorSet 0
// %prefilterMap = OpVariable %_ptr_UniformConstant_55 UniformConstant     ; Binding 13, DescriptorSet 0
//     %brdfLut = OpVariable %_ptr_UniformConstant_55 UniformConstant      ; Binding 14, DescriptorSet 0
// %_ptr_Output_v4float = OpTypePointer Output %v4float
//   %fragColor = OpVariable %_ptr_Output_v4float Output   ; Location 0
//      %uint_3 = OpConstant %uint 3
//      %uint_4 = OpConstant %uint 4
//      %uint_5 = OpConstant %uint 5
//      %uint_6 = OpConstant %uint 6
//     %uint_64 = OpConstant %uint 64
//      %uint_7 = OpConstant %uint 7
//      %uint_8 = OpConstant %uint 8
//      %uint_9 = OpConstant %uint 9
//     %uint_10 = OpConstant %uint 10
//     %uint_11 = OpConstant %uint 11
//     %uint_12 = OpConstant %uint 12
//     %uint_13 = OpConstant %uint 13
//     %uint_14 = OpConstant %uint 14
//    %uint_128 = OpConstant %uint 128
// %float_0_0174532924 = OpConstant %float 0.0174532924
// %float_57_2957802 = OpConstant %float 57.2957802
//     %Meshlet = OpTypeStruct %uint %uint %uint %uint
// %_runtimearr_Meshlet = OpTypeRuntimeArray %Meshlet  ; ArrayStride 16
//    %Meshlets = OpTypeStruct %_runtimearr_Meshlet    ; Block
// %_ptr_StorageBuffer_Meshlets = OpTypePointer StorageBuffer %Meshlets
//         %__2 = OpVariable %_ptr_StorageBuffer_Meshlets StorageBuffer    ; NonWritable, Binding 3, DescriptorSet 0
// %_runtimearr_uint = OpTypeRuntimeArray %uint                            ; ArrayStride 4
// %MeshletVertices = OpTypeStruct %_runtimearr_uint                       ; Block
// %_ptr_StorageBuffer_MeshletVertices = OpTypePointer StorageBuffer %MeshletVertices
//         %__3 = OpVariable %_ptr_StorageBuffer_MeshletVertices StorageBuffer     ; NonWritable, Binding 4, DescriptorSet 0
//       %uchar = OpTypeInt 8 0
// %_runtimearr_uchar = OpTypeRuntimeArray %uchar      ; ArrayStride 1
// %MeshletTriangles = OpTypeStruct %_runtimearr_uchar     ; Block
// %_ptr_StorageBuffer_MeshletTriangles = OpTypePointer StorageBuffer %MeshletTriangles
//         %__4 = OpVariable %_ptr_StorageBuffer_MeshletTriangles StorageBuffer    ; NonWritable, Binding 5, DescriptorSet 0
// %LoadedModelVertex = OpTypeStruct %v3float %float %v2float %v2float %v3float %float
// %_runtimearr_LoadedModelVertex = OpTypeRuntimeArray %LoadedModelVertex  ; ArrayStride 48
//    %Vertices = OpTypeStruct %_runtimearr_LoadedModelVertex              ; Block
// %_ptr_StorageBuffer_Vertices = OpTypePointer StorageBuffer %Vertices
//         %__5 = OpVariable %_ptr_StorageBuffer_Vertices StorageBuffer    ; NonWritable, Binding 6, DescriptorSet 0
// %_runtimearr_mat4v4float = OpTypeRuntimeArray %mat4v4float              ; ArrayStride 64
// %ModelMatrices = OpTypeStruct %_runtimearr_mat4v4float                  ; Block
// %_ptr_StorageBuffer_ModelMatrices = OpTypePointer StorageBuffer %ModelMatrices
//         %__6 = OpVariable %_ptr_StorageBuffer_ModelMatrices StorageBuffer   ; NonWritable, Binding 1, DescriptorSet 0

//                ; Function ApilaFS
//     %ApilaFS = OpFunction %void None %3
//           %5 = OpLabel
//      %albedo = OpVariable %_ptr_Function_v3float Function
//    %metallic = OpVariable %_ptr_Function_float Function
// %roughness_3 = OpVariable %_ptr_Function_float Function
//          %ao = OpVariable %_ptr_Function_float Function
//      %camera = OpVariable %_ptr_Function_CameraMatrices Function
// %cameraPosition = OpVariable %_ptr_Function_v3float Function
//     %param_4 = OpVariable %_ptr_Function_mat4v4float Function
//         %N_2 = OpVariable %_ptr_Function_v3float Function
//     %param_5 = OpVariable %_ptr_Function_v2float Function
//     %param_6 = OpVariable %_ptr_Function_v3float Function
//     %param_7 = OpVariable %_ptr_Function_v3float Function
//         %V_0 = OpVariable %_ptr_Function_v3float Function
//           %R = OpVariable %_ptr_Function_v3float Function
//        %F0_1 = OpVariable %_ptr_Function_v3float Function
//          %Lo = OpVariable %_ptr_Function_v3float Function
//           %i = OpVariable %_ptr_Function_int Function
//  %pointLight = OpVariable %_ptr_Function_PointLight_0 Function
//         %L_0 = OpVariable %_ptr_Function_v3float Function
//         %H_0 = OpVariable %_ptr_Function_v3float Function
//    %distance = OpVariable %_ptr_Function_float Function
// %attenuation = OpVariable %_ptr_Function_float Function
//    %radiance = OpVariable %_ptr_Function_v3float Function
//         %NDF = OpVariable %_ptr_Function_float Function
//     %param_8 = OpVariable %_ptr_Function_v3float Function
//     %param_9 = OpVariable %_ptr_Function_v3float Function
//    %param_10 = OpVariable %_ptr_Function_float Function
//           %G = OpVariable %_ptr_Function_float Function
//    %param_11 = OpVariable %_ptr_Function_v3float Function
//    %param_12 = OpVariable %_ptr_Function_v3float Function
//    %param_13 = OpVariable %_ptr_Function_v3float Function
//    %param_14 = OpVariable %_ptr_Function_float Function
//           %F = OpVariable %_ptr_Function_v3float Function
//    %param_15 = OpVariable %_ptr_Function_float Function
//    %param_16 = OpVariable %_ptr_Function_v3float Function
//   %numerator = OpVariable %_ptr_Function_v3float Function
// %denominator = OpVariable %_ptr_Function_float Function
//    %specular = OpVariable %_ptr_Function_v3float Function
//          %kS = OpVariable %_ptr_Function_v3float Function
//          %kD = OpVariable %_ptr_Function_v3float Function
//     %NdotL_0 = OpVariable %_ptr_Function_float Function
//         %F_0 = OpVariable %_ptr_Function_v3float Function
//    %param_17 = OpVariable %_ptr_Function_float Function
//    %param_18 = OpVariable %_ptr_Function_v3float Function
//    %param_19 = OpVariable %_ptr_Function_float Function
//        %kS_0 = OpVariable %_ptr_Function_v3float Function
//        %kD_0 = OpVariable %_ptr_Function_v3float Function
//  %irradiance = OpVariable %_ptr_Function_v3float Function
//    %param_20 = OpVariable %_ptr_Function_v3float Function
//     %diffuse = OpVariable %_ptr_Function_v3float Function
// %prefilteredColor = OpVariable %_ptr_Function_v3float Function
//    %param_21 = OpVariable %_ptr_Function_v3float Function
//        %brdf = OpVariable %_ptr_Function_v2float Function
//  %specular_0 = OpVariable %_ptr_Function_v3float Function
//     %ambient = OpVariable %_ptr_Function_v3float Function
//       %color = OpVariable %_ptr_Function_v3float Function
//         %292 = OpLoad %55 %albedoMap
//         %295 = OpLoad %v2float %vUv
//         %296 = OpImageSampleImplicitLod %v4float %292 %295
//         %297 = OpVectorShuffle %v3float %296 %296 0 1 2
//         %300 = OpExtInst %v3float %1 Pow %297 %299
//                OpStore %albedo %300
//         %303 = OpLoad %55 %metallicMap
//         %304 = OpLoad %v2float %vUv
//         %305 = OpImageSampleImplicitLod %v4float %303 %304
//         %306 = OpCompositeExtract %float %305 0
//                OpStore %metallic %306
//         %309 = OpLoad %55 %roughnessMap
//         %310 = OpLoad %v2float %vUv
//         %311 = OpImageSampleImplicitLod %v4float %309 %310
//         %312 = OpCompositeExtract %float %311 0
//                OpStore %roughness_3 %312
//         %315 = OpLoad %55 %aoMap
//         %316 = OpLoad %v2float %vUv
//         %317 = OpImageSampleImplicitLod %v4float %315 %316
//         %318 = OpCompositeExtract %float %317 0
//                OpStore %ao %318
//         %332 = OpAccessChain %_ptr_PushConstant_uint %__0 %int_0
//         %333 = OpLoad %uint %332
//         %335 = OpAccessChain %_ptr_StorageBuffer_CameraMatrices_0 %_ %int_0 %333
//         %336 = OpLoad %CameraMatrices_0 %335
//         %337 = OpCopyLogical %CameraMatrices %336
//                OpStore %camera %337
//         %340 = OpAccessChain %_ptr_Function_mat4v4float %camera %int_0
//         %341 = OpLoad %mat4v4float %340
//                OpStore %param_4 %341
//         %342 = OpFunctionCall %v3float %GetCameraPositionFromViewMatrix_mf44_ %param_4
//                OpStore %cameraPosition %342
//         %349 = OpLoad %v2float %vUv
//                OpStore %param_5 %349
//         %351 = OpLoad %v3float %vWorldPosition
//                OpStore %param_6 %351
//         %353 = OpLoad %v3float %vNormal
//                OpStore %param_7 %353
//         %354 = OpFunctionCall %v3float %GetNormalFromMap_s21_vf2_vf3_vf3_ %normalMap_0 %param_5 %param_6 %param_7
//                OpStore %N_2 %354
//         %356 = OpLoad %v3float %cameraPosition
//         %357 = OpLoad %v3float %vWorldPosition
//         %358 = OpFSub %v3float %356 %357
//         %359 = OpExtInst %v3float %1 Normalize %358
//                OpStore %V_0 %359
//         %361 = OpLoad %v3float %V_0
//         %362 = OpFNegate %v3float %361
//         %363 = OpLoad %v3float %N_2
//         %364 = OpExtInst %v3float %1 Reflect %362 %363
//                OpStore %R %364
//                OpStore %F0_1 %367
//         %368 = OpLoad %v3float %F0_1
//         %369 = OpLoad %v3float %albedo
//         %370 = OpLoad %float %metallic
//         %371 = OpCompositeConstruct %v3float %370 %370 %370
//         %372 = OpExtInst %v3float %1 FMix %368 %369 %371
//                OpStore %F0_1 %372
//                OpStore %Lo %374
//                OpStore %i %int_0
//                OpBranch %377
//         %377 = OpLabel
//                OpLoopMerge %379 %380 None
//                OpBranch %381
//         %381 = OpLabel
//         %382 = OpLoad %int %i
//         %383 = OpBitcast %uint %382
//         %390 = OpAccessChain %_ptr_StorageBuffer_uint %__1 %int_0
//         %391 = OpLoad %uint %390
//         %393 = OpULessThan %bool %383 %391
//                OpBranchConditional %393 %378 %379
//         %378 = OpLabel
//         %398 = OpLoad %int %i
//         %400 = OpAccessChain %_ptr_StorageBuffer_PointLight %__1 %int_4 %398
//         %401 = OpLoad %PointLight %400
//         %402 = OpCopyLogical %PointLight_0 %401
//                OpStore %pointLight %402
//         %404 = OpAccessChain %_ptr_Function_v3float %pointLight %int_0
//         %405 = OpLoad %v3float %404
//         %406 = OpLoad %v3float %vWorldPosition
//         %407 = OpFSub %v3float %405 %406
//         %408 = OpExtInst %v3float %1 Normalize %407
//                OpStore %L_0 %408
//         %410 = OpLoad %v3float %V_0
//         %411 = OpLoad %v3float %L_0
//         %412 = OpFAdd %v3float %410 %411
//         %413 = OpExtInst %v3float %1 Normalize %412
//                OpStore %H_0 %413
//         %415 = OpAccessChain %_ptr_Function_v3float %pointLight %int_0
//         %416 = OpLoad %v3float %415
//         %417 = OpLoad %v3float %vWorldPosition
//         %418 = OpFSub %v3float %416 %417
//         %419 = OpExtInst %float %1 Length %418
//                OpStore %distance %419
//         %421 = OpLoad %float %distance
//         %422 = OpLoad %float %distance
//         %423 = OpFMul %float %421 %422
//         %424 = OpFDiv %float %float_1 %423
//                OpStore %attenuation %424
//         %427 = OpAccessChain %_ptr_Function_v3float %pointLight %int_2
//         %428 = OpLoad %v3float %427
//         %429 = OpLoad %float %attenuation
//         %430 = OpVectorTimesScalar %v3float %428 %429
//                OpStore %radiance %430
//         %433 = OpLoad %v3float %N_2
//                OpStore %param_8 %433
//         %435 = OpLoad %v3float %H_0
//                OpStore %param_9 %435
//         %437 = OpLoad %float %roughness_3
//                OpStore %param_10 %437
//         %438 = OpFunctionCall %float %DistributionGGX_vf3_vf3_f1_ %param_8 %param_9 %param_10
//                OpStore %NDF %438
//         %441 = OpLoad %v3float %N_2
//                OpStore %param_11 %441
//         %443 = OpLoad %v3float %V_0
//                OpStore %param_12 %443
//         %445 = OpLoad %v3float %L_0
//                OpStore %param_13 %445
//         %447 = OpLoad %float %roughness_3
//                OpStore %param_14 %447
//         %448 = OpFunctionCall %float %GeometrySmithDirect_vf3_vf3_vf3_f1_ %param_11 %param_12 %param_13 %param_14
//                OpStore %G %448
//         %450 = OpLoad %v3float %H_0
//         %451 = OpLoad %v3float %V_0
//         %452 = OpDot %float %450 %451
//         %453 = OpExtInst %float %1 FMax %452 %float_0
//                OpStore %param_15 %453
//         %456 = OpLoad %v3float %F0_1
//                OpStore %param_16 %456
//         %457 = OpFunctionCall %v3float %FresnelSchlick_f1_vf3_ %param_15 %param_16
//                OpStore %F %457
//         %459 = OpLoad %float %NDF
//         %460 = OpLoad %float %G
//         %461 = OpFMul %float %459 %460
//         %462 = OpLoad %v3float %F
//         %463 = OpVectorTimesScalar %v3float %462 %461
//                OpStore %numerator %463
//         %466 = OpLoad %v3float %N_2
//         %467 = OpLoad %v3float %V_0
//         %468 = OpDot %float %466 %467
//         %469 = OpExtInst %float %1 FMax %468 %float_0
//         %470 = OpFMul %float %float_4 %469
//         %471 = OpLoad %v3float %N_2
//         %472 = OpLoad %v3float %L_0
//         %473 = OpDot %float %471 %472
//         %474 = OpExtInst %float %1 FMax %473 %float_0
//         %475 = OpFMul %float %470 %474
//         %477 = OpFAdd %float %475 %float_9_99999975en05
//                OpStore %denominator %477
//         %479 = OpLoad %v3float %numerator
//         %480 = OpLoad %float %denominator
//         %481 = OpCompositeConstruct %v3float %480 %480 %480
//         %482 = OpFDiv %v3float %479 %481
//                OpStore %specular %482
//         %484 = OpLoad %v3float %F
//                OpStore %kS %484
//         %487 = OpLoad %v3float %kS
//         %488 = OpFSub %v3float %486 %487
//                OpStore %kD %488
//         %489 = OpLoad %float %metallic
//         %490 = OpFSub %float %float_1 %489
//         %491 = OpLoad %v3float %kD
//         %492 = OpVectorTimesScalar %v3float %491 %490
//                OpStore %kD %492
//         %494 = OpLoad %v3float %N_2
//         %495 = OpLoad %v3float %L_0
//         %496 = OpDot %float %494 %495
//         %497 = OpExtInst %float %1 FMax %496 %float_0
//                OpStore %NdotL_0 %497
//         %498 = OpLoad %v3float %kD
//         %499 = OpLoad %v3float %albedo
//         %500 = OpFMul %v3float %498 %499
//         %501 = OpCompositeConstruct %v3float %float_3_14159274 %float_3_14159274 %float_3_14159274
//         %502 = OpFDiv %v3float %500 %501
//         %503 = OpLoad %v3float %specular
//         %504 = OpFAdd %v3float %502 %503
//         %505 = OpLoad %v3float %radiance
//         %506 = OpFMul %v3float %504 %505
//         %507 = OpLoad %float %NdotL_0
//         %508 = OpVectorTimesScalar %v3float %506 %507
//         %509 = OpLoad %v3float %Lo
//         %510 = OpFAdd %v3float %509 %508
//                OpStore %Lo %510
//                OpBranch %380
//         %380 = OpLabel
//         %511 = OpLoad %int %i
//         %513 = OpIAdd %int %511 %int_1
//                OpStore %i %513
//                OpBranch %377
//         %379 = OpLabel
//         %515 = OpLoad %v3float %N_2
//         %516 = OpLoad %v3float %V_0
//         %517 = OpDot %float %515 %516
//         %518 = OpExtInst %float %1 FMax %517 %float_0
//                OpStore %param_17 %518
//         %521 = OpLoad %v3float %F0_1
//                OpStore %param_18 %521
//         %523 = OpLoad %float %roughness_3
//                OpStore %param_19 %523
//         %524 = OpFunctionCall %v3float %FresnelSchlickRoughness_f1_vf3_f1_ %param_17 %param_18 %param_19
//                OpStore %F_0 %524
//         %526 = OpLoad %v3float %F_0
//                OpStore %kS_0 %526
//         %528 = OpLoad %v3float %kS_0
//         %529 = OpCompositeConstruct %v3float %float_1 %float_1 %float_1
//         %530 = OpFSub %v3float %529 %528
//                OpStore %kD_0 %530
//         %531 = OpLoad %float %metallic
//         %532 = OpFSub %float %float_1 %531
//         %533 = OpLoad %v3float %kD_0
//         %534 = OpVectorTimesScalar %v3float %533 %532
//                OpStore %kD_0 %534
//         %537 = OpLoad %55 %irradianceMap
//         %539 = OpLoad %v3float %N_2
//                OpStore %param_20 %539
//         %540 = OpFunctionCall %v2float %DirectionToEquirectangularUv_vf3_ %param_20
//         %541 = OpImageSampleImplicitLod %v4float %537 %540
//         %542 = OpVectorShuffle %v3float %541 %541 0 1 2
//                OpStore %irradiance %542
//         %544 = OpLoad %v3float %irradiance
//         %545 = OpLoad %v3float %albedo
//         %546 = OpFMul %v3float %544 %545
//                OpStore %diffuse %546
//         %549 = OpLoad %55 %prefilterMap
//         %551 = OpLoad %v3float %R
//                OpStore %param_21 %551
//         %552 = OpFunctionCall %v2float %DirectionToEquirectangularUv_vf3_ %param_21
//         %553 = OpLoad %float %roughness_3
//         %554 = OpAccessChain %_ptr_PushConstant_uint %__0 %int_2
//         %555 = OpLoad %uint %554
//         %556 = OpISub %uint %555 %uint_1
//         %557 = OpConvertUToF %float %556
//         %558 = OpFMul %float %553 %557
//         %559 = OpImageSampleExplicitLod %v4float %549 %552 Lod %558
//         %560 = OpVectorShuffle %v3float %559 %559 0 1 2
//                OpStore %prefilteredColor %560
//         %563 = OpLoad %55 %brdfLut
//         %564 = OpLoad %v3float %N_2
//         %565 = OpLoad %v3float %V_0
//         %566 = OpDot %float %564 %565
//         %567 = OpExtInst %float %1 FMax %566 %float_0
//         %568 = OpLoad %float %roughness_3
//         %569 = OpCompositeConstruct %v2float %567 %568
//         %570 = OpImageSampleImplicitLod %v4float %563 %569
//         %571 = OpVectorShuffle %v2float %570 %570 0 1
//                OpStore %brdf %571
//         %573 = OpLoad %v3float %prefilteredColor
//         %574 = OpLoad %v3float %F_0
//         %575 = OpAccessChain %_ptr_Function_float %brdf %uint_0
//         %576 = OpLoad %float %575
//         %577 = OpVectorTimesScalar %v3float %574 %576
//         %578 = OpAccessChain %_ptr_Function_float %brdf %uint_1
//         %579 = OpLoad %float %578
//         %580 = OpCompositeConstruct %v3float %579 %579 %579
//         %581 = OpFAdd %v3float %577 %580
//         %582 = OpFMul %v3float %573 %581
//                OpStore %specular_0 %582
//         %584 = OpLoad %v3float %kD_0
//         %585 = OpLoad %v3float %diffuse
//         %586 = OpFMul %v3float %584 %585
//         %587 = OpLoad %v3float %specular_0
//         %588 = OpFAdd %v3float %586 %587
//         %589 = OpLoad %float %ao
//         %590 = OpVectorTimesScalar %v3float %588 %589
//                OpStore %ambient %590
//         %592 = OpLoad %v3float %ambient
//         %593 = OpLoad %v3float %Lo
//         %594 = OpFAdd %v3float %592 %593
//                OpStore %color %594
//         %595 = OpLoad %v3float %color
//         %596 = OpLoad %v3float %color
//         %597 = OpFAdd %v3float %596 %486
//         %598 = OpFDiv %v3float %595 %597
//                OpStore %color %598
//         %601 = OpLoad %v3float %color
//         %602 = OpCompositeExtract %float %601 0
//         %603 = OpCompositeExtract %float %601 1
//         %604 = OpCompositeExtract %float %601 2
//         %605 = OpCompositeConstruct %v4float %602 %603 %604 %float_1
//                OpStore %fragColor %605
//                OpReturn
//                OpFunctionEnd

//                ; Function GetCameraPositionFromViewMatrix_mf44_
// %GetCameraPositionFromViewMatrix_mf44_ = OpFunction %v3float None %11
//        %view = OpFunctionParameter %_ptr_Function_mat4v4float
//          %14 = OpLabel
//          %65 = OpLoad %mat4v4float %view
//          %66 = OpExtInst %mat4v4float %1 MatrixInverse %65
//          %69 = OpCompositeExtract %v4float %66 3
//          %70 = OpVectorShuffle %v3float %69 %69 0 1 2
//                OpReturnValue %70
//                OpFunctionEnd

//                ; Function DistributionGGX_vf3_vf3_f1_
// %DistributionGGX_vf3_vf3_f1_ = OpFunction %float None %17
//           %N = OpFunctionParameter %_ptr_Function_v3float
//           %H = OpFunctionParameter %_ptr_Function_v3float
//   %roughness = OpFunctionParameter %_ptr_Function_float
//          %22 = OpLabel
//           %a = OpVariable %_ptr_Function_float Function
//          %a2 = OpVariable %_ptr_Function_float Function
//       %NdotH = OpVariable %_ptr_Function_float Function
//      %NdotH2 = OpVariable %_ptr_Function_float Function
//         %num = OpVariable %_ptr_Function_float Function
//       %denom = OpVariable %_ptr_Function_float Function
//          %74 = OpLoad %float %roughness
//          %75 = OpLoad %float %roughness
//          %76 = OpFMul %float %74 %75
//                OpStore %a %76
//          %78 = OpLoad %float %a
//          %79 = OpLoad %float %a
//          %80 = OpFMul %float %78 %79
//                OpStore %a2 %80
//          %82 = OpLoad %v3float %N
//          %83 = OpLoad %v3float %H
//          %84 = OpDot %float %82 %83
//          %86 = OpExtInst %float %1 FMax %84 %float_0
//                OpStore %NdotH %86
//          %88 = OpLoad %float %NdotH
//          %89 = OpLoad %float %NdotH
//          %90 = OpFMul %float %88 %89
//                OpStore %NdotH2 %90
//          %92 = OpLoad %float %a2
//                OpStore %num %92
//          %94 = OpLoad %float %NdotH2
//          %95 = OpLoad %float %a2
//          %97 = OpFSub %float %95 %float_1
//          %98 = OpFMul %float %94 %97
//          %99 = OpFAdd %float %98 %float_1
//                OpStore %denom %99
//         %101 = OpLoad %float %denom
//         %102 = OpFMul %float %float_3_14159274 %101
//         %103 = OpLoad %float %denom
//         %104 = OpFMul %float %102 %103
//                OpStore %denom %104
//         %105 = OpLoad %float %num
//         %106 = OpLoad %float %denom
//         %107 = OpFDiv %float %105 %106
//                OpReturnValue %107
//                OpFunctionEnd

//                ; Function GeometrySchlickGGXDirect_f1_f1_
// %GeometrySchlickGGXDirect_f1_f1_ = OpFunction %float None %23
//       %NdotV = OpFunctionParameter %_ptr_Function_float
// %roughness_0 = OpFunctionParameter %_ptr_Function_float
//          %27 = OpLabel
//           %r = OpVariable %_ptr_Function_float Function
//           %k = OpVariable %_ptr_Function_float Function
//       %num_0 = OpVariable %_ptr_Function_float Function
//     %denom_0 = OpVariable %_ptr_Function_float Function
//         %111 = OpLoad %float %roughness_0
//         %112 = OpFAdd %float %111 %float_1
//                OpStore %r %112
//         %114 = OpLoad %float %r
//         %115 = OpLoad %float %r
//         %116 = OpFMul %float %114 %115
//         %118 = OpFDiv %float %116 %float_8
//                OpStore %k %118
//         %120 = OpLoad %float %NdotV
//                OpStore %num_0 %120
//         %122 = OpLoad %float %NdotV
//         %123 = OpLoad %float %k
//         %124 = OpFSub %float %float_1 %123
//         %125 = OpFMul %float %122 %124
//         %126 = OpLoad %float %k
//         %127 = OpFAdd %float %125 %126
//                OpStore %denom_0 %127
//         %128 = OpLoad %float %num_0
//         %129 = OpLoad %float %denom_0
//         %130 = OpFDiv %float %128 %129
//                OpReturnValue %130
//                OpFunctionEnd

//                ; Function GeometrySmithDirect_vf3_vf3_vf3_f1_
// %GeometrySmithDirect_vf3_vf3_vf3_f1_ = OpFunction %float None %28
//         %N_0 = OpFunctionParameter %_ptr_Function_v3float
//           %V = OpFunctionParameter %_ptr_Function_v3float
//           %L = OpFunctionParameter %_ptr_Function_v3float
// %roughness_1 = OpFunctionParameter %_ptr_Function_float
//          %34 = OpLabel
//     %NdotV_0 = OpVariable %_ptr_Function_float Function
//       %NdotL = OpVariable %_ptr_Function_float Function
//        %ggx2 = OpVariable %_ptr_Function_float Function
//       %param = OpVariable %_ptr_Function_float Function
//     %param_0 = OpVariable %_ptr_Function_float Function
//        %ggx1 = OpVariable %_ptr_Function_float Function
//     %param_1 = OpVariable %_ptr_Function_float Function
//     %param_2 = OpVariable %_ptr_Function_float Function
//         %134 = OpLoad %v3float %N_0
//         %135 = OpLoad %v3float %V
//         %136 = OpDot %float %134 %135
//         %137 = OpExtInst %float %1 FMax %136 %float_0
//                OpStore %NdotV_0 %137
//         %139 = OpLoad %v3float %N_0
//         %140 = OpLoad %v3float %L
//         %141 = OpDot %float %139 %140
//         %142 = OpExtInst %float %1 FMax %141 %float_0
//                OpStore %NdotL %142
//         %145 = OpLoad %float %NdotV_0
//                OpStore %param %145
//         %147 = OpLoad %float %roughness_1
//                OpStore %param_0 %147
//         %148 = OpFunctionCall %float %GeometrySchlickGGXDirect_f1_f1_ %param %param_0
//                OpStore %ggx2 %148
//         %151 = OpLoad %float %NdotL
//                OpStore %param_1 %151
//         %153 = OpLoad %float %roughness_1
//                OpStore %param_2 %153
//         %154 = OpFunctionCall %float %GeometrySchlickGGXDirect_f1_f1_ %param_1 %param_2
//                OpStore %ggx1 %154
//         %155 = OpLoad %float %ggx1
//         %156 = OpLoad %float %ggx2
//         %157 = OpFMul %float %155 %156
//                OpReturnValue %157
//                OpFunctionEnd

//                ; Function FresnelSchlick_f1_vf3_
// %FresnelSchlick_f1_vf3_ = OpFunction %v3float None %35
//    %cosTheta = OpFunctionParameter %_ptr_Function_float
//          %F0 = OpFunctionParameter %_ptr_Function_v3float
//          %39 = OpLabel
//         %160 = OpLoad %v3float %F0
//         %161 = OpLoad %v3float %F0
//         %162 = OpCompositeConstruct %v3float %float_1 %float_1 %float_1
//         %163 = OpFSub %v3float %162 %161
//         %164 = OpLoad %float %cosTheta
//         %165 = OpFSub %float %float_1 %164
//         %166 = OpExtInst %float %1 FClamp %165 %float_0 %float_1
//         %168 = OpExtInst %float %1 Pow %166 %float_5
//         %169 = OpVectorTimesScalar %v3float %163 %168
//         %170 = OpFAdd %v3float %160 %169
//                OpReturnValue %170
//                OpFunctionEnd

//                ; Function FresnelSchlickRoughness_f1_vf3_f1_
// %FresnelSchlickRoughness_f1_vf3_f1_ = OpFunction %v3float None %40
//  %cosTheta_0 = OpFunctionParameter %_ptr_Function_float
//        %F0_0 = OpFunctionParameter %_ptr_Function_v3float
// %roughness_2 = OpFunctionParameter %_ptr_Function_float
//          %45 = OpLabel
//         %173 = OpLoad %v3float %F0_0
//         %174 = OpLoad %float %roughness_2
//         %175 = OpFSub %float %float_1 %174
//         %176 = OpCompositeConstruct %v3float %175 %175 %175
//         %177 = OpLoad %v3float %F0_0
//         %178 = OpExtInst %v3float %1 FMax %176 %177
//         %179 = OpLoad %v3float %F0_0
//         %180 = OpFSub %v3float %178 %179
//         %181 = OpLoad %float %cosTheta_0
//         %182 = OpFSub %float %float_1 %181
//         %183 = OpExtInst %float %1 FClamp %182 %float_0 %float_1
//         %184 = OpExtInst %float %1 Pow %183 %float_5
//         %185 = OpVectorTimesScalar %v3float %180 %184
//         %186 = OpFAdd %v3float %173 %185
//                OpReturnValue %186
//                OpFunctionEnd

//                ; Function SampleSphericalMap_vf3_
// %SampleSphericalMap_vf3_ = OpFunction %v2float None %47
//           %v = OpFunctionParameter %_ptr_Function_v3float
//          %50 = OpLabel
//     %invAtan = OpVariable %_ptr_Function_v2float Function
//        %uv_0 = OpVariable %_ptr_Function_v2float Function
//         %189 = OpLoad %v3float %v
//         %190 = OpExtInst %v3float %1 Normalize %189
//                OpStore %v %190
//                OpStore %invAtan %194
//         %198 = OpAccessChain %_ptr_Function_float %v %uint_2
//         %199 = OpLoad %float %198
//         %201 = OpAccessChain %_ptr_Function_float %v %uint_0
//         %202 = OpLoad %float %201
//         %203 = OpExtInst %float %1 Atan2 %199 %202
//         %205 = OpAccessChain %_ptr_Function_float %v %uint_1
//         %206 = OpLoad %float %205
//         %207 = OpExtInst %float %1 Asin %206
//         %208 = OpCompositeConstruct %v2float %203 %207
//                OpStore %uv_0 %208
//         %209 = OpLoad %v2float %invAtan
//         %210 = OpLoad %v2float %uv_0
//         %211 = OpFMul %v2float %210 %209
//                OpStore %uv_0 %211
//         %213 = OpLoad %v2float %uv_0
//         %214 = OpCompositeConstruct %v2float %float_0_5 %float_0_5
//         %215 = OpFAdd %v2float %213 %214
//                OpStore %uv_0 %215
//         %216 = OpLoad %v2float %uv_0
//                OpReturnValue %216
//                OpFunctionEnd

//                ; Function DirectionToEquirectangularUv_vf3_
// %DirectionToEquirectangularUv_vf3_ = OpFunction %v2float None %47
//   %direction = OpFunctionParameter %_ptr_Function_v3float
//          %53 = OpLabel
//     %param_3 = OpVariable %_ptr_Function_v3float Function
//         %220 = OpLoad %v3float %direction
//                OpStore %param_3 %220
//         %221 = OpFunctionCall %v2float %SampleSphericalMap_vf3_ %param_3
//                OpReturnValue %221
//                OpFunctionEnd

//                ; Function GetNormalFromMap_s21_vf2_vf3_vf3_
// %GetNormalFromMap_s21_vf2_vf3_vf3_ = OpFunction %v3float None %58
//   %normalMap = OpFunctionParameter %_ptr_UniformConstant_55
//          %uv = OpFunctionParameter %_ptr_Function_v2float
// %worldPosition = OpFunctionParameter %_ptr_Function_v3float
// %vertexNormal = OpFunctionParameter %_ptr_Function_v3float
//          %64 = OpLabel
// %tangentNormal = OpVariable %_ptr_Function_v3float Function
//          %Q1 = OpVariable %_ptr_Function_v3float Function
//          %Q2 = OpVariable %_ptr_Function_v3float Function
//         %st1 = OpVariable %_ptr_Function_v2float Function
//         %st2 = OpVariable %_ptr_Function_v2float Function
//         %N_1 = OpVariable %_ptr_Function_v3float Function
//           %T = OpVariable %_ptr_Function_v3float Function
//           %B = OpVariable %_ptr_Function_v3float Function
//         %TBN = OpVariable %_ptr_Function_mat3v3float Function
//         %225 = OpLoad %55 %normalMap
//         %226 = OpLoad %v2float %uv
//         %227 = OpImageSampleImplicitLod %v4float %225 %226
//         %228 = OpVectorShuffle %v3float %227 %227 0 1 2
//         %230 = OpVectorTimesScalar %v3float %228 %float_2
//         %231 = OpCompositeConstruct %v3float %float_1 %float_1 %float_1
//         %232 = OpFSub %v3float %230 %231
//                OpStore %tangentNormal %232
//         %234 = OpLoad %v3float %worldPosition
//         %235 = OpDPdx %v3float %234
//                OpStore %Q1 %235
//         %237 = OpLoad %v3float %worldPosition
//         %238 = OpDPdy %v3float %237
//                OpStore %Q2 %238
//         %240 = OpLoad %v2float %uv
//         %241 = OpDPdx %v2float %240
//                OpStore %st1 %241
//         %243 = OpLoad %v2float %uv
//         %244 = OpDPdy %v2float %243
//                OpStore %st2 %244
//         %246 = OpLoad %v3float %vertexNormal
//         %247 = OpExtInst %v3float %1 Normalize %246
//                OpStore %N_1 %247
//         %249 = OpLoad %v3float %Q1
//         %250 = OpAccessChain %_ptr_Function_float %st2 %uint_1
//         %251 = OpLoad %float %250
//         %252 = OpVectorTimesScalar %v3float %249 %251
//         %253 = OpLoad %v3float %Q2
//         %254 = OpAccessChain %_ptr_Function_float %st1 %uint_1
//         %255 = OpLoad %float %254
//         %256 = OpVectorTimesScalar %v3float %253 %255
//         %257 = OpFSub %v3float %252 %256
//         %258 = OpExtInst %v3float %1 Normalize %257
//                OpStore %T %258
//         %260 = OpLoad %v3float %N_1
//         %261 = OpLoad %v3float %T
//         %262 = OpExtInst %v3float %1 Cross %260 %261
//         %263 = OpExtInst %v3float %1 Normalize %262
//         %264 = OpFNegate %v3float %263
//                OpStore %B %264
//         %268 = OpLoad %v3float %T
//         %269 = OpLoad %v3float %B
//         %270 = OpLoad %v3float %N_1
//         %271 = OpCompositeExtract %float %268 0
//         %272 = OpCompositeExtract %float %268 1
//         %273 = OpCompositeExtract %float %268 2
//         %274 = OpCompositeExtract %float %269 0
//         %275 = OpCompositeExtract %float %269 1
//         %276 = OpCompositeExtract %float %269 2
//         %277 = OpCompositeExtract %float %270 0
//         %278 = OpCompositeExtract %float %270 1
//         %279 = OpCompositeExtract %float %270 2
//         %280 = OpCompositeConstruct %v3float %271 %272 %273
//         %281 = OpCompositeConstruct %v3float %274 %275 %276
//         %282 = OpCompositeConstruct %v3float %277 %278 %279
//         %283 = OpCompositeConstruct %mat3v3float %280 %281 %282
//                OpStore %TBN %283
//         %284 = OpLoad %mat3v3float %TBN
//         %285 = OpLoad %v3float %tangentNormal
//         %286 = OpMatrixTimesVector %v3float %284 %285
//         %287 = OpExtInst %v3float %1 Normalize %286
//                OpReturnValue %287
//                OpFunctionEnd

//
// Unit tests.
// Each entry point below exercises one feature of the backend. "./compile_shaders.jai - test" compiles them
// and runs spirv-val on every output in the build folder.
//

TestData :: struct {
   i:       s32;
   u:       u32;
   f:       f32;
   v2:      f32x2;
   v3:      f32x3;
   v4:      f32x4;
   m4:      mat4;
   ints:    *s32;
   floats:  *f32;
   vectors: *f32x4;
   inner:   *TestInner;
   bytes:   *u8;
}

TestInner :: struct {
   value:   f32;
   indices: s32x3;
}

TestOut :: struct { uv: f32x2; }
TestPrim :: struct { }

TestIntegerArithmeticS32 :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: s32 = 7;
   b: s32 = 3;
   c := a + b;
   c = c - b;
   c = c * a;
   c = c + data.i;
   data.i = c;
} @mesh @1_1_1 @1_1 @triangles

TestIntegerArithmeticU32 :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: u32 = 7;
   b: u32 = 3;
   c := a + b;
   c = c - b;
   c = c * a;
   data.u = c + data.u;
} @mesh @1_1_1 @1_1 @triangles

TestIntegerArithmetic64 :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: s64 = 7;
   b: s64 = 3;
   c := a * b - a + b;
   d: u64 = 9;
   e := d * d + d - d;
} @mesh @1_1_1 @1_1 @triangles

TestFloatArithmetic :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: f32 = 1.5;
   b: f32 = 0.25;
   c := a + b;
   c = c - b;
   c = c * a;
   c = c / b;
   data.f = c + data.f;
} @mesh @1_1_1 @1_1 @triangles

TestVectorArithmetic :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := f32x3.{1, 2, 3};
   b := f32x3.{4, 5, 6};
   c := a + b;
   c = c - a;
   c = c * b;
   c = c / b;
   data.v3 = c;

   x := f32x2.{1, 2};
   y := data.v2;
   z := (x + y) * (x - y) / y;
   o[0].uv = z;
} @mesh @1_1_1 @1_1 @triangles

TestUnaryMinus :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   v := -data.v3;
   data.v3 = -v;
} @mesh @1_1_1 @1_1 @triangles

TestCompoundAssign :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 1;
   i += 2;
   i *= 3;

   f: f32 = 1;
   f += 2;
   f *= 3;

   v := f32x3.{1, 1, 1};
   v += data.v3;
   v *= data.v3;

   data.f += f;
   data.i *= i;
   data.ints[1] += i;
} @mesh @1_1_1 @1_1 @triangles

TestIf :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 10) {
      data.i = 10;
   }
} @mesh @1_1_1 @1_1 @triangles

TestIfElse :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 10) {
      data.f = 1;
   } else {
      data.f = 2;
   }
} @mesh @1_1_1 @1_1 @triangles

TestIfElseChain :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 0) {
      data.f = 0;
   } else if (data.i < 10) {
      data.f = 1;
   } else if (data.i < 20) {
      data.f = 2;
   } else {
      data.f = 3;
   }
} @mesh @1_1_1 @1_1 @triangles

TestNestedIf :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 10) {
      if (data.u < 5) {
         data.f = 1;
      } else {
         if (data.i < 3) data.f = 2;
      }
   }
} @mesh @1_1_1 @1_1 @triangles

TestUnsignedCompare :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: u32 = 3;
   if (a < data.u)  data.u = a;
   b: u64 = 3;
   c: u64 = 4;
   if (b < c)       data.u = 1;
   d: s64 = -3;
   e: s64 = 4;
   if (d < e)       data.u = 2;
} @mesh @1_1_1 @1_1 @triangles

TestWhile :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   sum: f32 = 0;
   while (i < data.i) {
      sum += data.floats[i];
      i += 1;
   }
   data.f = sum;
} @mesh @1_1_1 @1_1 @triangles

TestWhileBreakContinue :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   while true {
      i += 1;
      if (i < 3) continue;
      if (data.i < i) break;
      data.ints[i] = i;
   }
} @mesh @1_1_1 @1_1 @triangles

TestNestedWhile :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   while (i < 4) {
      j: s32 = 0;
      while (j < 4) {
         if (j < i) {
            j += 1;
            continue;
         }
         data.ints[i * 4 + j] = i + j;
         j += 1;
      }
      i += 1;
   }
} @mesh @1_1_1 @1_1 @triangles

TestIntegerCasts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: s32 = -5;
   b := cast(u32) a;
   c := cast(s32) b;
   d := cast(s64) a;
   e := cast(u64) a;
   f := cast(s32) d;
   g := cast(u32) e;
   h := data.bytes[0];
   i := cast(u32) h;
   j := cast(s32) h;
   k := cast(u64) h;
} @mesh @1_1_1 @1_1 @triangles

TestIntToFloatCasts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := cast(f32) data.i;
   b := cast(f32) data.u;
   v := vectorcast(f32x2, s32x2.{1, 2});
   w := vectorcast(f32x3, u32x3.{1, 2, 3});
   data.f = a + b;
   data.v2 = v;
   data.v3 = w;
} @mesh @1_1_1 @1_1 @triangles

TestVectorIntegerCasts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := s32x3.{-1, 2, 3};
   b := asuint(a);
   d := asint(u32x4.{1, 2, 3, 4});
} @mesh @1_1_1 @1_1 @triangles

// a vector cant be cast (see UnsupportedVectorCast): vectorcast converts each component, asfloat, asint, asuint reinterpret the bits
TestVectorConversions :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i := s32x2.{ data.i, 0x3F80_0000 };
   data.v2 = asfloat(i);                                // OpBitcast: .{ bits of data.i, 1.0 }
   data.v2 += vectorcast(f32x2, i);                     // OpConvertSToF
   data.u = vectorcast(u32x3, data.v3).y;               // OpConvertFToU
   n := vectorcast(s16x3, s32x3.{ data.i, 70000, -1 }); // OpSConvert (wraps)
   data.i = n.y;
} @mesh @1_1_1 @1_1 @triangles

TestBuiltinIds :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(1, 1);
   index := workgroupid.x * 64 + localinvocationid.x;
   data.ints[index] = cast(s32) index;
} @mesh @64_1_1 @1_1 @triangles

TestSetMeshOutputs :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   meshvertices[0].position = .{ 0, 0, 0, 1 };
   meshvertices[1].position = .{ 1, 0, 0, 1 };
   meshvertices[2].position = .{ 0, 1, 0, 1 };
   meshvertices[0].pointSize = 1;
   meshtriangles[0] = .{ 0, 1, 2 };
   o[0].uv = .{ 0, 0 };
   o[1].uv = .{ 1, 0 };
   o[2].uv = .{ 0, 1 };
} @mesh @1_1_1 @3_1 @triangles

// intrinsics take the arguments in the order of the parameters, named arguments are put in their place
TestSetMeshOutputsNamedArguments :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(primitiveCount = 2, vertexCount = 4);
} @mesh @1_1_1 @4_2 @triangles

// the per primitive builtins. a fragment shader reads primitiveId as primitiveid
TestMeshPerPrimitiveBuiltins :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   meshvertices[0].position = .{ 0, 0, 0, 1 };
   meshvertices[1].position = .{ 1, 0, 0, 1 };
   meshvertices[2].position = .{ 0, 1, 0, 1 };
   meshtriangles[0] = .{ 0, 1, 2 };
   meshprimitives[0].primitiveId = data.i;
   meshprimitives[0].layer = 0;
   meshprimitives[0].viewportIndex = 0;
   meshprimitives[0].cullPrimitive = data.f < 0;
} @mesh @1_1_1 @3_1 @triangles

TestLocalStruct :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   s: TestInner;
   s.value = data.f;
   s.indices = .{ 1, 2, 3 };
   s.indices.y = 5;
   data.f = s.value;
   data.i = s.indices.y;
} @mesh @1_1_1 @1_1 @triangles

TestStructLiteral :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   t := TestInner.{ data.f, s32x3.{ data.i, data.i, data.i } };
   data.f = t.value;
   data.i = t.indices.z;
} @mesh @1_1_1 @1_1 @triangles

TestBufferStructCopy :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.inner[1] = data.inner[0];
   data.inner.* = data.inner[2];
} @mesh @1_1_1 @1_1 @triangles

TestBufferStructAccess :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   inner := data.inner[2];
   data.f = inner.value + data.inner[1].value;
   data.inner[0].indices.z = inner.indices.x;
   data.inner.value = 4;
} @mesh @1_1_1 @1_1 @triangles

TestBufferPointerIndexing :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.ints[0] = data.ints[1] + data.ints[data.i];
   data.floats[data.u] = data.floats[0] * 2;
   data.vectors[3] = data.vectors[2];
   data.vectors[1].y = data.vectors[0].x;
} @mesh @1_1_1 @1_1 @triangles

TestBufferPointers :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   q := *data.f;
   q.* = 2;
   y := q.*;
   v := *data.inner.indices;
   v.x = data.i;
   data.ints = data.ints;
} @mesh @1_1_1 @1_1 @triangles

TestFixedArray :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: [4] f32;
   a[0] = 1;
   a[1] = a[0] + 1;
   i: s32 = 2;
   a[i] = data.f;
   data.f = a[1] + a[i];
} @mesh @1_1_1 @1_1 @triangles

TestFixedArrayLoop :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: [8] s32;
   i: s32 = 0;
   while (i < 8) {
      a[i] = i * i;
      i += 1;
   }
   data.i = a[3];
} @mesh @1_1_1 @1_1 @triangles

TestFixedArrayOfVectors :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: [3] f32x3;
   a[0] = data.v3;
   a[1].y = 2;
   data.v3 = a[1] + a[0];
} @mesh @1_1_1 @1_1 @triangles

TestBoolLocals :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   b := true;
   c: bool = false;
   d := data.i < 3;
   if b  data.i = 1;
   if c  data.i = 2;
   if d  data.i = 3;
} @mesh @1_1_1 @1_1 @triangles

TestHelperVoid :: (data: *TestData, value: s32) {
   using spirvIntrinsics;
   data.i = value;
}

TestHelperVoidEarlyReturn :: (data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 0) return;
   data.i = 0;
}

TestHelperAdd :: (a: f32, b: f32) -> f32 {
   using spirvIntrinsics;
   return a + b;
}

TestHelperVector :: (a: f32x3, s: f32) -> f32x3 {
   using spirvIntrinsics;
   return a * f32x3.{s, s, s};
}

TestHelperNested :: (a: f32, b: f32) -> f32 {
   using spirvIntrinsics;
   return TestHelperAdd(a, b) * TestHelperAdd(b, a);
}

TestHelperEarlyReturn :: (a: s32) -> s32 {
   using spirvIntrinsics;
   if (a < 0) return 0;
   return a;
}

TestHelperPointer :: (data: *TestData) -> s32 {
   using spirvIntrinsics;
   data.f = 1;
   return data.i;
}

TestHelperLoop :: (n: s32) -> s32 {
   using spirvIntrinsics;
   i: s32 = 0;
   sum: s32 = 0;
   while (i < n) {
      sum += i;
      i += 1;
   }
   return sum;
}

TestFunctionCalls :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = TestHelperPointer(data);
   TestHelperVoid(data, 3);
   TestHelperVoidEarlyReturn(data);
   data.f = TestHelperAdd(data.f, 1);
   data.v3 = TestHelperVector(data.v3, 2);
   data.f = TestHelperNested(1, 2);
   data.i = TestHelperEarlyReturn(data.i);
   data.i = TestHelperLoop(data.i);
} @mesh @1_1_1 @1_1 @triangles

TestSharedHelperA :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.f = TestHelperAdd(1, 2);
} @mesh @1_1_1 @1_1 @triangles

TestSharedHelperB :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   x := TestHelperAdd(v.uv.x, v.uv.y);
   return f32x4.{ x, x, x, 1 };
} @fragment

TestMathIntrinsics :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.v3;
   b := f32x3.{0, 1, 0};
   data.f = dot(a, b) + length(a);
   data.v3 = normalize(a) + cross(a, b) + reflect(a, b);
   data.v3 = lerp(a, b, f32x3.{0.5, 0.5, 0.5});
   data.v3 = max(a, b);
   data.f = max(data.f, 1) + clamp(data.f, 0, 1);
   data.f = atan2(data.f, 2) + asin(data.f);
} @mesh @1_1_1 @1_1 @triangles

TestPowOverloads :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.f = pow(data.f, 2);
   data.v2 = pow(data.v2, f32x2.{2, 2});
   data.v3 = pow(data.v3, f32x3.{2, 2, 2});
   data.v4 = pow(data.v4, f32x4.{2, 2, 2, 2});
} @mesh @1_1_1 @1_1 @triangles

TestMatrixOps :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   m := data.m4;
   v := m * data.v4;
   n := mul(m, inverse(m));
   data.v4 = n * v;
   column := m[2];
   data.f = column.y + m[1].x;
} @mesh @1_1_1 @1_1 @triangles

TestMatrix3 :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   m: mat3;
   m[0] = f32x3.{1, 0, 0};
   m[1] = f32x3.{0, 1, 0};
   m[2] = data.v3;
   data.v3 = m * data.v3;
} @mesh @1_1_1 @1_1 @triangles

TestMeshTransform :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(1, 1);
   meshvertices[localinvocationid.x].position = data.m4 * data.vectors[localinvocationid.x];
} @mesh @32_1_1 @32_1 @triangles

TestFragmentConstant :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   return f32x4.{ 1, 0, 1, 1 };
} @fragment

TestFragmentDerivatives :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   d := ddx(v.uv) + ddy(v.uv);
   w := ddx(data.v3) - ddy(data.v3);
   return f32x4.{ d.x, d.y, w.z, 1 };
} @fragment

TestFragmentTextures :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   a := ImageSample(images[data.i], samplers[data.u], v.uv);
   b := ImageSampleLod(images[data.i + 1], samplers[data.u], v.uv, data.f);
   return f32x4.{ a.x + b.y, a.y, a.z, b.w };
} @fragment

// the indices in the heaps instead of the heap accesses
TestFragmentTextureIndices :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   a := ImageSample(data.u, data.u + 1, v.uv);
   b := ImageSampleLod(cast(u32) data.i, data.u, v.uv, data.f);
   c := ImageSamples32(data.u, 0, v.uv);
   d := ImageSample(images[data.i], samplers[data.u], v.uv);
   return a + b + d + f32x4.{ xx c.x, 0, 0, 0 };
} @fragment

TestFragmentBranching :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   color := f32x4.{ 0, 0, 0, 1 };
   if (data.i < 0) {
      color = data.v4;
   } else {
      color = ImageSample(images[data.i], samplers[data.u], v.uv);
   }
   return color;
} @fragment

TestRgenData :: struct {
   tlas:   u64;
   image:  s32;
   values: *f32;
}

TestRayPayload :: struct {
   color: f32x4;
   hit:   bool;
}

TestRgenTraceRay :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   coordinates := s32x2.{ xx launchid.x, xx launchid.y };
   size := launchsize.x * launchsize.y;
   payload.color = f32x4.{ 0, 0, 0, 0 };
   TraceRay(data.tlas, .Opaque | .TerminateOnFirstHit, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   ImageWrite(images[data.image], coordinates, payload.color);
} @rgen

TestRgenImageIndex :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   TraceRay(data.tlas, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   ImageWrite(cast(u32) data.image, .{ 0, 0 }, payload.color);
} @rgen

TestRgenTraceRayNamedArguments :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   TraceRay(data.tlas, .Opaque, 0xFF, 0, 0, 0, rayDirection = f32x3.{ 0, 0, 1 }, rayOrigin = f32x3.{ 1, 2, 3 }, rayTMax = 500, rayTMin = 0.25, payload = *payload);
   ImageWrite(texel = payload.color, image = images[data.image], coordinate = .{ 0, 0 });
} @rgen

TestRgenTwoPayloads :: (data: *TestRgenData) {
   using spirvIntrinsics;
   first: TestRayPayload; @payload
   second: TestRgenPayloadB; @payload
   TraceRay(data.tlas, 1, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *first);
   TraceRay(data.tlas, 1, 0xFF, 0, 0, 1, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 1, 0 }, 1000, *second);
   data.values[0] = second.distance;
} @rgen

testGlobalPayload: TestRayPayload; @payload
testGlobalPayloadIn: TestRayPayload; @payloadin

TestRgenGlobalPayload :: (data: *TestRgenData) {
   using spirvIntrinsics;
   testGlobalPayload.color = f32x4.{ 0, 0, 0, 0 };
   TraceRay(data.tlas, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *testGlobalPayload);
   ImageWrite(images[data.image], .{ 0, 0 }, testGlobalPayload.color);
} @rgen

TestRmissGlobalPayloadIn :: (data: *TestRgenData) {
   using spirvIntrinsics;
   testGlobalPayloadIn.hit = false;
   testGlobalPayloadIn.color = f32x4.{ 0, 0, 1, 1 };
} @rmiss

// a miss shader doesnt have to use a payload
TestRmissNoPayload :: (data: *TestRgenData) {
   using spirvIntrinsics;
   data.values[0] = 1;
} @rmiss

// the hit attributes of a triangle hit are its barycentrics
TestRchitHitAttributes :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   attribs: f32x2; @hitattribute
   barycentrics := f32x3.{ 1 - attribs.x - attribs.y, attribs.x, attribs.y };
   payload.color = f32x4.{ barycentrics.x, barycentrics.y, barycentrics.z, cast(f32) hitkind };
} @rchit

// an any hit shader can ignore the hit (alpha test) or stop the ray
TestRahit :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   attribs: f32x2; @hitattribute
   alpha := data.values[primitiveid] * attribs.x;
   if alpha < 0.5  IgnoreIntersection();
   if raytmax > 100  TerminateRay();
   payload.hit = true;
} @rahit

// an intersection shader reports the hits of procedural geometry, the hit attributes are what it wrote
TestRint :: (data: *TestRgenData) {
   using spirvIntrinsics;
   attribs: f32x2; @hitattribute
   attribs = f32x2.{ 0.25, 0.5 };
   t := (data.values[0] - objectrayorigin.z) / objectraydirection.z;
   if t > raytmin && t < raytmax  ReportIntersection(t, 1);
} @rint

TestCallableData :: struct {
   value: f32;
}

// a callable shader gets the data of the caller
TestRgenExecuteCallable :: (data: *TestRgenData) {
   using spirvIntrinsics;
   callable: TestCallableData; @callabledata
   callable.value = 2;
   ExecuteCallable(0, *callable);
   data.values[0] = callable.value;
} @rgen

// these are Volatile in the ray tracing shaders (except any hit), the invocation can be in another subgroup after TraceRay
TestRgenSubgroupBuiltins :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   before := subgroupinvocationid;
   TraceRay(data.tlas, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   data.values[0] = cast(f32) (subgroupinvocationid - before + subgroupsize);
} @rgen

TestRchitSubgroupBuiltins :: (data: *TestRgenData) { using spirvIntrinsics; data.values[0] = cast(f32) (subgroupinvocationid + subgroupsize) + raytmax; } @rchit
TestRmissSubgroupBuiltins :: (data: *TestRgenData) { using spirvIntrinsics; data.values[0] = cast(f32) (subgroupinvocationid + subgroupsize) + raytmax; } @rmiss
TestRahitSubgroupBuiltins :: (data: *TestRgenData) { using spirvIntrinsics; data.values[0] = cast(f32) (subgroupinvocationid + subgroupsize) + raytmax; } @rahit
TestRintSubgroupBuiltins  :: (data: *TestRgenData) { using spirvIntrinsics; data.values[0] = cast(f32) (subgroupinvocationid + subgroupsize) + raytmax; } @rint
TestRcallSubgroupBuiltins :: (data: *TestRgenData) { using spirvIntrinsics; data.values[0] = cast(f32) (subgroupinvocationid + subgroupsize); } @rcall

TestRcall :: (data: *TestRgenData) {
   using spirvIntrinsics;
   incoming: TestCallableData; @callabledatain
   incoming.value *= cast(f32) launchid.x;
} @rcall

// a ray traced inline: a shadow ray from a fragment shader
TestFragmentRayQuery :: (v: TestOut, p: TestPrim, data: *TestRgenData) -> f32x4 {
   using spirvIntrinsics;
   q: RayQuery;
   RayQueryInitialize(*q, data.tlas, .Opaque | .TerminateOnFirstHit, 0xFF, f32x3.{ v.uv.x, v.uv.y, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {}
   shadow := ifx RayQueryGetCommittedType(*q) == .Triangle then 0.2 else 1.0;
   return f32x4.{ shadow, shadow, shadow, 1 };
} @fragment

TestRayQueryData :: struct {
   tlas:    u64;
   t:       f32;
   bary:    f32x2;
   indices: s32x4;
   origin:  f32x3;
   dir:     f32x3;
   flags:   u32;
}

// every function of a ray query. the committed argument says which intersection (the committed one or the candidate one)
TestComputeRayQuery :: (data: *TestRayQueryData) {
   using spirvIntrinsics;
   q: RayQuery;
   RayQueryInitialize(*q, data.tlas, .Opaque, 0xFF, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {
      if RayQueryGetCandidateType(*q) == .Triangle {
         if RayQueryGetIntersectionFrontFace(*q, false) && RayQueryGetIntersectionT(*q, false) > 0  RayQueryConfirmIntersection(*q);
      } else {
         if RayQueryGetIntersectionCandidateAABBOpaque(*q)  RayQueryGenerateIntersection(*q, 5);
      }
   }

   if RayQueryGetCommittedType(*q) != .None {
      data.t = RayQueryGetIntersectionT(*q, true) + RayQueryGetRayTMin(*q);
      data.bary = RayQueryGetIntersectionBarycentrics(*q, true);
      data.indices = s32x4.{ RayQueryGetIntersectionInstanceCustomIndex(*q, true), RayQueryGetIntersectionInstanceId(*q, true), RayQueryGetIntersectionGeometryIndex(*q, true), RayQueryGetIntersectionPrimitiveIndex(*q, true) };
      data.origin = RayQueryGetIntersectionObjectRayOrigin(*q, true) + RayQueryGetWorldRayOrigin(*q);
      data.dir = RayQueryGetIntersectionObjectRayDirection(*q, true) + RayQueryGetWorldRayDirection(*q);
      data.dir += RayQueryGetIntersectionObjectToWorld(*q, true) * f32x4.{ 0, 0, 0, 1 } + RayQueryGetIntersectionWorldToObject(*q, true) * f32x4.{ 1, 0, 0, 0 };
      data.flags = cast(u32) RayQueryGetRayFlags(*q);
      data.flags += RayQueryGetIntersectionInstanceShaderBindingTableRecordOffset(*q, true);
   }
   RayQueryTerminate(*q);
} @compute @1

TestComputeRayQueryPositionFetch :: (data: *TestRayQueryData) {
   using spirvIntrinsics;
   q: RayQuery;
   RayQueryInitialize(*q, data.tlas, .NoOpaque, 0xFF, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {
      if RayQueryGetCandidateType(*q) == .Triangle {
         candidate := RayQueryGetIntersectionTriangleVertexPositions(*q, false);
         if candidate[0].z > 0  RayQueryConfirmIntersection(*q);
      }
   }

   if RayQueryGetCommittedType(*q) == .Triangle {
      p := RayQueryGetIntersectionTriangleVertexPositions(*q, true);
      data.dir = normalize(cross(p[1] - p[0], p[2] - p[0]));
      data.origin = (p[0] + p[1] + p[2]) / 3;
   }
} @compute @1

// the code after a return that isnt in a runtime if is unreachable. its variables must still be declared since the loop after them starts new blocks that use them.
TestRayQueryAfterReturnHelper :: (data: *TestRayQueryData, $EARLY := false) -> f32 {
   using spirvIntrinsics;
   #if EARLY {
      return 1;
   }
   q: RayQuery;
   RayQueryInitialize(*q, data.tlas, .Opaque, 0xFF, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {}
   return RayQueryGetIntersectionT(*q, true);
}

TestRayQueryAfterReturn :: (data: *TestRayQueryData) {
   using spirvIntrinsics;
   data.t = TestRayQueryAfterReturnHelper(data, true) + TestRayQueryAfterReturnHelper(data, false);
} @compute @1

TestHitObjectData :: struct {
   tlas:    u64;
   hint:    u32;
   t:       f32;
   bary:    f32x2;
   indices: s32x4;
   origin:  f32x3;
   dir:     f32x3;
   flags:   u32;
   kind:    u32;
   sbt:     u32;
   handle:  u32x2;
}

// the trace finds the hit, the invocations are reordered by it, then its shader is run
TestRgenHitObject :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   attribs: f32x2; @hitobjectattribute
   h: HitObject;
   HitObjectTraceRay(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   ReorderThread(*h);

   if HitObjectIsHit(*h) {
      HitObjectGetAttributes(*h, *attribs);
      data.bary = attribs;
      data.t = HitObjectGetRayTMin(*h) + HitObjectGetRayTMax(*h);
      data.indices = s32x4.{ HitObjectGetInstanceCustomIndex(*h), HitObjectGetInstanceId(*h), HitObjectGetGeometryIndex(*h), HitObjectGetPrimitiveIndex(*h) };
      data.origin = HitObjectGetObjectRayOrigin(*h) + HitObjectGetWorldRayOrigin(*h);
      data.dir = HitObjectGetObjectRayDirection(*h) + HitObjectGetWorldRayDirection(*h);
      data.dir += HitObjectGetObjectToWorld(*h) * f32x4.{ 0, 0, 0, 1 } + HitObjectGetWorldToObject(*h) * f32x4.{ 1, 0, 0, 0 };
      data.flags = cast(u32) HitObjectGetRayFlags(*h);
      data.kind = HitObjectGetHitKind(*h);
      data.sbt = HitObjectGetShaderBindingTableRecordIndex(*h);
      data.handle = HitObjectGetShaderRecordBufferHandle(*h);
      HitObjectSetShaderBindingTableRecordIndex(*h, 2);
   } else if HitObjectIsMiss(*h) || HitObjectIsEmpty(*h) {
      data.t = 0;
   }

   HitObjectExecuteShader(*h, *payload);
} @rgen

TestRgenHitObjectPositionFetch :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   h: HitObject;
   HitObjectTraceRay(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   if HitObjectIsHit(*h) {
      p := HitObjectGetIntersectionTriangleVertexPositions(*h);
      data.origin = p[0];
      data.dir = cross(p[1] - p[0], p[2] - p[0]);
   }
} @rgen

// the overloads: the hint and its bits
TestRgenHitObjectReorder :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   h: HitObject;
   HitObjectTraceRay(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   ReorderThread(*h, data.hint, 4);
   ReorderThread(data.hint, 2);
   HitObjectReorderExecuteShader(*h, *payload);
   HitObjectReorderExecuteShader(*h, *payload, data.hint, 4);

   HitObjectTraceReorderExecute(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   HitObjectTraceReorderExecute(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload, data.hint, 4);
   ImageWrite(0, .{ 0, 0 }, payload.color);
} @rgen

testGlobalHitObjectAttributes: f32x2; @hitobjectattribute

// a hit object made without tracing: a miss, nothing, or the hit of a ray query
TestRgenHitObjectRecord :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   h: HitObject;
   HitObjectRecordEmpty(*h);
   HitObjectRecordMiss(*h, .Opaque, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   HitObjectExecuteShader(*h, *payload);

   q: RayQuery;
   RayQueryInitialize(*q, data.tlas, .Opaque, 0xFF, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {}
   HitObjectRecordFromQuery(*h, *q, 0, *testGlobalHitObjectAttributes);
   HitObjectRecordFromQuery(*h, *q, 1, *testGlobalHitObjectAttributes, 3);
   HitObjectExecuteShader(*h, *payload);
} @rgen

// closest hit and miss shaders can trace into a hit object and run it, they cant reorder
TestRchitHitObject :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   incoming: TestRayPayload; @payloadin
   payload: TestRayPayload; @payload
   h: HitObject;
   HitObjectTraceRay(*h, data.tlas, .Opaque, 0xFF, 0, 1, 0, worldrayorigin, 0.001, worldraydirection, 1000, *payload);
   if HitObjectIsHit(*h)  HitObjectExecuteShader(*h, *payload);
   incoming.color = payload.color;
} @rchit

TestRmissHitObject :: (data: *TestHitObjectData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   h: HitObject;
   HitObjectRecordMiss(*h, .Opaque, 1, worldrayorigin, 0.001, worldraydirection, 1000);
   HitObjectExecuteShader(*h, *payload);
} @rmiss

TestRgenPayloadB :: struct {
   distance: f32;
}

TestRchit :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   payload.hit = true;
   payload.color = f32x4.{ data.values[0], 0, 0, 1 };
} @rchit

// the positions of the hit triangle come from the acceleration structure (SPV_KHR_ray_tracing_position_fetch)
TestRchitPositionFetch :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   p := hittrianglevertexpositions;
   n := normalize(cross(p[1] - p[0], p[2] - p[0]));
   corner := hittrianglevertexpositions[data.image];
   payload.color = f32x4.{ n.x, n.y, n.z, corner.x };
} @rchit

TestRahitPositionFetch :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   if hittrianglevertexpositions[0].y > data.values[0]  IgnoreIntersection();
} @rahit

TestRmiss :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   payload.hit = false;
   if (data.image < 0)  payload.color = f32x4.{ 0, 0, 0, 1 };
} @rmiss

TestCompileTimeConstant :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.f = PI * 2;
} @mesh @1_1_1 @1_1 @triangles

TestComparisonsSigned :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.i;
   b: s32 = 3;
   if (a <  b)  data.ints[0] = 1;
   if (a >  b)  data.ints[1] = 1;
   if (a <= b)  data.ints[2] = 1;
   if (a >= b)  data.ints[3] = 1;
   if (a == b)  data.ints[4] = 1;
   if (a != b)  data.ints[5] = 1;
   c: s64 = 1;
   d: s64 = 2;
   if (c >= d)  data.ints[6] = 1;
} @mesh @1_1_1 @1_1 @triangles

TestComparisonsUnsigned :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.u;
   b: u32 = 3;
   if (a <  b)  data.ints[0] = 1;
   if (a >  b)  data.ints[1] = 1;
   if (a <= b)  data.ints[2] = 1;
   if (a >= b)  data.ints[3] = 1;
   if (a == b)  data.ints[4] = 1;
   if (a != b)  data.ints[5] = 1;
   if (data.bytes[0] > data.bytes[1])  data.ints[6] = 1;
} @mesh @1_1_1 @1_1 @triangles

TestComparisonsFloat :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.f;
   if (a <  3)    data.ints[0] = 1;
   if (a >  3)    data.ints[1] = 1;
   if (a <= 3)    data.ints[2] = 1;
   if (a >= 3)    data.ints[3] = 1;
   if (a == 3)    data.ints[4] = 1;
   if (a != 3)    data.ints[5] = 1;
   if (data.v3.x < data.v3.y)  data.ints[6] = 1;
} @mesh @1_1_1 @1_1 @triangles

TestComparisonsBool :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.i < 3;
   b := data.u < 3;
   if (a == b)  data.ints[0] = 1;
   if (a != b)  data.ints[1] = 1;
} @mesh @1_1_1 @1_1 @triangles

TestComparisonResultStored :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   bigger := data.f > 1;
   equal := data.i == 2;
   while (data.i != 0) {
      data.i -= 1;
   }
   if bigger  data.f = 1;
   if equal   data.f = 2;
} @mesh @1_1_1 @1_1 @triangles

TestLogicalOperators :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if (data.i < 3 && data.u > 2)                  data.ints[0] = 1;
   if (data.i < 3 || data.u > 2)                  data.ints[1] = 1;
   if (data.i < 3 && data.u > 2 && data.f > 0)    data.ints[2] = 1;
   if ((data.i < 3 || data.u > 2) && data.f > 0)  data.ints[3] = 1;
   both := data.i == 1 && data.u == 1;
   either := data.i == 1 || data.u == 1;
   if (both || either)                            data.ints[4] = 1;
} @mesh @1_1_1 @1_1 @triangles

// the right side must only be evaluated when needed. the store into data.ints is a side effect that must not happen if the left side decides.
TestLogicalShortCircuit :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   while (i < data.i && data.ints[i] != 0) {
      i += 1;
   }
   if (data.inner.value > 0 || TestHelperPointer(data) > 0)  data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

TestLogicalNot :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   if !(data.i < 3)  data.i = 0;
   b := !(data.f == 1);
   if (!b && !(data.u > 1))  data.f = 0;
} @mesh @1_1_1 @1_1 @triangles

TestIntegerDivMod :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = data.i / 2;
   data.i = data.i % 3;
   data.u = data.u / 2;
   data.u = data.u % 3;
   a: s64 = 100;
   b: u64 = 100;
   a = a / -7 + a % 7;
   b = b / 7 + b % 7;
} @mesh @1_1_1 @1_1 @triangles

TestCompoundAssignAll :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 100;
   i += 1;
   i -= 2;
   i *= 3;
   i /= 4;
   i %= 5;
   i &= 0xff;
   i |= 0x100;
   i ^= 3;
   i <<= 2;
   i >>= 1;
   data.i = i;

   f: f32 = 1;
   f -= 0.5;
   f /= 2;
   data.f -= f;
   data.v3 -= f32x3.{1, 1, 1};
   data.ints[2] /= 2;
} @mesh @1_1_1 @1_1 @triangles

TestBitwise :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.u = (data.u & 3) | (data.u ^ 0xf0);
   data.i = (data.i & 7) | (data.i ^ 2);
   data.u = ~data.u;
   data.i = ~data.i;
} @mesh @1_1_1 @1_1 @triangles

TestShifts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.u = (data.u << 2) >> 1;
   data.i = (data.i << 3) >> 2;
   amount: u32 = 4;
   data.u = data.u << amount;
} @mesh @1_1_1 @1_1 @triangles

// like jai: a shift by the bit size or more is 0 (or all sign bits for >> of a signed value), so a shift by a variable is checked (unless it is ,small).
// >>,logical is a logical shift of a signed value. a constant is folded the same way.
TestShiftSemantics :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = data.i >>,logical 1;
   data.i = data.i >> data.u;
   data.i = data.i >>,logical data.u;
   data.u = data.u <<,small data.u;
   data.i <<= data.i;
   NEGATIVE : s32 : -8;
   data.i = NEGATIVE >>,logical 1;   // 0x7FFF_FFFC
   data.i = NEGATIVE >> 40;          // -1
   ONE : u32 : 1;
   data.u = ONE << 40;               // 0
} @mesh @1_1_1 @1_1 @triangles

// two buffer pointers can point to the same memory, like in jai: the variables are AliasedPointer, so b.value is read after a.value is written
TestBufferPointerAliasing :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.inner;
   b := data.inner;
   a.value = 1;
   data.f = b.value;
} @mesh @1_1_1 @1_1 @triangles

TestBump :: (data: *TestData) -> s32 {
   using spirvIntrinsics;
   data.i += 1;
   return data.i;
}

TestPair :: struct { a: s32; b: s32; }

// like jai, the left side of an assignment (its address, and its value for +=) is evaluated before the right side, and the values of a struct literal in the order they are written
TestEvaluationOrder :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.ints[TestBump(data)] = TestBump(data);
   data.ints[TestBump(data)] += TestBump(data);
   pair := TestPair.{ b = TestBump(data), a = TestBump(data) };
   data.u = xx (pair.a - pair.b);
} @mesh @1_1_1 @1_1 @triangles

// named return values are stored in the outputs they name (a is location 0), and evaluated in the order of the outputs
TestFragmentNamedReturns :: (v: TestOut, p: TestPrim, data: *TestData) -> a: f32x4, b: f32x4 {
   using spirvIntrinsics;
   return b = f32x4.{ 1, 1, 1, 1 }, a = f32x4.{ v.uv.x, 2, 2, 2 };
} @fragment

TestFloatToIntCasts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = cast(s32) data.f;
   data.u = cast(u32) data.f;
   a := cast(s64) data.f;
   b := cast(u64) data.f;
   data.bytes[0] = cast(u8) data.f;
   v := vectorcast(s32x3, data.v3);
} @mesh @1_1_1 @1_1 @triangles

TestTextureLodLiteral :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   a := ImageSampleLod(images[data.i], samplers[data.u], v.uv, 2);
   b := ImageSample(images[data.i], samplers[data.u], f32x2.{ 0.5, 0.5 });
   return f32x4.{ a.x + b.x, a.y, a.z, b.w };
} @fragment

TestTextureInt :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   c := ImageSamples32(images[data.i], samplers[data.u], v.uv);
   return f32x4.{ 0, 0, 0, cast(f32) c.w };
} @fragment

TestU8Literals :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   h: u8 = 200;
   data.u = cast(u32) h;
   data.bytes[0] = 7;
   data.bytes[1] = h + 3;
   if (data.bytes[2] < 128)  data.bytes[2] = 255;
} @mesh @1_1_1 @1_1 @triangles

TestConstantNestedStructLiteral :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   s := TestInner.{ 3, s32x3.{ 1, 2, 3 } };
   data.f = s.value;
   data.inner.* = s;
} @mesh @1_1_1 @1_1 @triangles

TestStoreLocalStructToBuffer :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   s := data.inner[0];
   s.value += 1;
   data.inner[1] = s;
   t: TestInner;
   data.inner.* = t;
} @mesh @1_1_1 @1_1 @triangles

TestDefaults :: struct {
   a: f32 = 1.5;
   b: s32;
   c: f32x3 = .{ 1, 2, 3 };
   d: u32 = 7;
   e: f32 = ---;
}

TestNamedStructLiteral :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   s := TestInner.{ value = data.f };
   t := TestInner.{ indices = .{ 1, 2, 3 }, value = 2 };
   data.f = s.value + t.value;
   data.inner.* = TestInner.{ indices = s32x3.{ data.i, 0, 0 } };
} @mesh @1_1_1 @1_1 @triangles

TestStructLiteralDefaults :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := TestDefaults.{ b = data.i };
   b := TestDefaults.{};
   d := TestDefaults.{ d = 1, a = data.f };
   data.f = a.a + b.c.y + d.a + cast(f32) d.d + cast(f32) a.b;
} @mesh @1_1_1 @1_1 @triangles

TestNode :: struct {
   value:    f32;
   next:     *TestNode;
   children: *TestNodePair;
}

// indirect recursion. TestNode -> TestNodePair -> TestNode
TestNodePair :: struct {
   left:  *TestNode;
   right: *TestNode;
}

TestListData :: struct {
   head: *TestNode;
}

TestRecursivePointerType :: (o: [] TestOut, p: [] TestPrim, data: *TestListData) {
   using spirvIntrinsics;
   node := data.head;
   sum: f32 = 0;
   i: s32 = 0;
   while (i < 4) {
      sum += node.value;
      node = node.next;
      i += 1;
   }
   data.head.value = sum + data.head.children.left.value + data.head.children.right.next.value;
} @mesh @1_1_1 @1_1 @triangles

// break in the outer loop after an inner loop must target the outer loop.
TestBreakAfterNestedLoop :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   while (i < 10) {
      j: s32 = 0;
      while (j < 3) {
         if (j == 1) continue;
         j += 1;
      }
      if (data.i < i) break;
      i += 1;
      if (i == 5) continue;
      data.ints[i] = j;
   }
   data.i = i;
} @mesh @1_1_1 @1_1 @triangles

TestIfx :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   one: s32 = 1;
   two: s32 = 2;
   data.i = ifx data.i < 3 then one else two;
   data.f = ifx data.u > 2 then data.f * 2 else 0.5;
   data.v3 = ifx data.i == 0 then data.v3 else f32x3.{ 1, 2, 3 };
   s := ifx data.i == 0 then data.inner[0] else data.inner[1];
   data.f += s.value;
   // only the taken branch is evaluated
   data.i = ifx data.i < 0 then TestHelperPointer(data) else data.i + 1;
} @mesh @1_1_1 @1_1 @triangles

TEST_STATIC_IF_VALUE :: 2;

TestStaticIf :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   #if true  data.i = 1;
   #if false {
      // not typechecked by jai so this must not reach the backend either
      thisDoesNotExist = 5;
   } else {
      data.i = 2;
   }
   #if TEST_STATIC_IF_VALUE == {
      case 1;  data.f = 1;
      case 2;  data.f = 2;
      case;    data.f = 3;
   }
} @mesh @1_1_1 @1_1 @triangles

TestForRange :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   for 0..3  data.ints[it] = xx it;
   for i: 1..data.i  data.f += cast(f32) i;
   for < 0..data.i  data.ints[it] = xx (it * 2);
   first: s32 = 2;
   for first..data.i {
      if (it == 3) continue;
      if (it == 7) break;
      data.ints[it] = it;
   }
} @mesh @1_1_1 @1_1 @triangles

TestForFixedArray :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: [4] f32;
   for 0..3  a[it] = cast(f32) it;
   sum: f32 = 0;
   for a  sum += it;
   for < a  sum *= it;
   for v, i: a {
      if (i == 2) break;
      data.floats[i] = v;
   }
   data.f = sum;
} @mesh @1_1_1 @1_1 @triangles

TestForArrayView :: (o: [] TestOut, p: [] TestPrim, data: *ArrayShaderData) {
   using spirvIntrinsics;
   sum: s32 = 0;
   for data.lights  sum += it;
   for < data.lights  sum += it * cast(s32) it_index;
   data.lights[0] = sum;
} @mesh @1_1_1 @1_1 @triangles

TestForNested :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   for i: 0..3 {
      for j: 0..3 {
         if (j > i) break;
         data.ints[i * 4 + j] = xx (i + j);
      }
      if (i == data.i) break;
   }
} @mesh @1_1_1 @1_1 @triangles

TestMacroAssign :: (v: s32, w: f32 = 3, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   caller.data.ints[0] = v;
   caller.data.ints[1] = v;
   caller.data.f = w;
}

TestMacroWrapper :: (d: *TestData, x: s32) #expand {
   using spirvIntrinsics;
   data := d;
   TestMacroAssign(x + 1);
}

TestMacroClampPositive :: (x: f32) -> f32 #expand {
   using spirvIntrinsics;
   if x < 0 return 0;
   if x > 100 {
      return 100;
   } else if x > 50 {
      return x * 0.5;
   }
   return x;
}

TestMacroStoreIfPositive :: (d: *TestData, x: s32) #expand {
   using spirvIntrinsics;
   if x < 0 return;
   d.i = x;
}

TestMacroZero :: () -> f32 #expand {
   using spirvIntrinsics;
   return 0;
}

// arguments are matched to parameters by name, and default values are used for missing ones.
TestMacroArguments :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestMacroAssign(w = data.f * 2, v = data.i + 1);
   TestMacroAssign(data.i);
   TestMacroAssign(5, 6);
} @mesh @1_1_1 @1_1 @triangles

// an argument is evaluated once even if the parameter is used more than once.
TestMacroArgumentEvaluatedOnce :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestMacroAssign(TestHelperPointer(data));
} @mesh @1_1_1 @1_1 @triangles

TestMacroNested :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestMacroWrapper(data, data.i);
   data.f = MacroDouble(MacroDouble(data.f));
} @mesh @1_1_1 @1_1 @triangles

TestMacroEarlyReturn :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.f = TestMacroClampPositive(data.f);
   TestMacroStoreIfPositive(data, data.i - 5);
   i: s32 = 0;
   while (i < 4) {
      data.floats[i] = TestMacroClampPositive(data.floats[i]);
      i += 1;
   }
   data.f += TestMacroZero();
} @mesh @1_1_1 @1_1 @triangles

// caller.x is x of the scope the macro is called from. it is x itself: a value, an lvalue, the base of an access chain, a constant...
TestMacroCallerScope :: (caller := #scope_caller) #expand {
   using spirvIntrinsics;
   x := caller.count;
   caller.count = x + 1;
   caller.count += caller.N;
   caller.data.v4.y = caller.data.f;
   caller.data.ints[2] = caller.local.a + caller.arr[1];
   caller.local.b = caller.data.floats[caller.count];
   p := *caller.data.i;
   p.* += 1;
   TestMacroIncrement(*caller.count, 1);
   caller.data.i += TestHelperPointer(caller.data);
   for caller.arr  caller.count += it;
   TestMacroInnerScope(caller);
}

// a scope can be passed on, the value is found from the scope of the outer macro (caller.value) and the one this is called from (inner.value)
TestMacroInnerScope :: (outer: Scope, inner := #scope_caller) #expand {
   using spirvIntrinsics;
   outer.data.i += outer.count + inner.x;
}

TestMacroScopeAccess :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   N :: 4;
   Local :: struct { a: s32; b: f32; }
   local := Local.{ 1, 2 };
   arr := s32.[1, 2, 3];
   count: s32 = 0;
   TestMacroCallerScope();
   data.i = count;
   data.f = local.b;
} @mesh @1_1_1 @1_1 @triangles

TestMacroIncrement :: (p: *s32, amount: s32) #expand {
   using spirvIntrinsics;
   p.* += amount;
}

TestMacroLoadEither :: (p: *s32, other: *s32, useOther: bool) -> s32 #expand {
   using spirvIntrinsics;
   if useOther  p = other;
   return p.*;
}

TestMacroNextInt :: (p: *s32) -> s32 #expand {
   using spirvIntrinsics;
   p += 1;
   return p.*;
}

// a pointer to buffer memory is a variable in the macro, it can be changed
TestMacroPointerArguments :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestMacroIncrement(data.ints, data.i);
   data.i = TestMacroLoadEither(data.ints, *data.inner.indices.y, data.f > 0);
   data.i += TestMacroNextInt(data.ints);
} @mesh @1_1_1 @1_1 @triangles

// a pointer to a workgroup variable is used directly by the macro, spirv doesnt allow storing it
TestMacroWorkgroupPointer :: (data: *TestComputeData) {
   using spirvIntrinsics;
   counter: s32; @workgroup
   if localinvocationindex == 0  counter = 0;
   WorkgroupBarrier();
   TestMacroIncrement(*counter, 1);
} @compute @8_8

TestIncrement :: (p: *s32, amount: s32) { p.* += amount; }

// a pointer to a workgroup variable can be given to a procedure too
TestWorkgroupPointerPassed :: (data: *TestComputeData) {
   using spirvIntrinsics;
   counter: s32; @workgroup
   if localinvocationindex == 0  counter = 0;
   WorkgroupBarrier();
   TestIncrement(*counter, 1);
} @compute @8_8

// the pointers in an array point to buffer memory, like the other pointers
TestPointerArrayData :: struct {
   ptrs:    [2] *s32;
   inners:  [2] *TestInner;
   nested:  [2] [2] *f32;
   views:   [] *s32;
   result:  s32;
}

TestPointerArrays :: (o: [] TestOut, p: [] TestPrim, data: *TestPointerArrayData) {
   using spirvIntrinsics;
   data.ptrs[1].* = 5;
   data.result = data.ptrs[0].* + data.ptrs[1][2];
   data.inners[1].value = 2;
   data.nested[1][0].* = data.inners[0].value;
   local := data.ptrs;
   data.result += local[0].*;
   for data.ptrs  data.result += it.*;
   data.views[1].* = data.result;
   data.ptrs[0] = data.ptrs[1] + 1;
} @mesh @1_1_1 @1_1 @triangles

TEST_PRINT_FORMAT :: "constant format %\n";

// DebugPrint is written like jai's print, the specifiers of printf come from the types
TestDebugPrint :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   DebugPrint("i = %, u = %, f = %\n", data.i, data.u, data.f);
   DebugPrint("v3 = %, v4 = %, positional: %2 %1, then % \% done\n", data.v3, data.v4, data.i);
   DebugPrint("bool % small % big % double % pointer % enum %\n", data.f > 0, cast(u8) data.u, cast(s64) data.i, cast(f64) data.f, data.ints, RayFlags.Opaque);
   DebugPrint("no arguments\n");
   DebugPrint(TEST_PRINT_FORMAT, data.i);
} @mesh @1_1_1 @1_1 @triangles

// pointer arithmetic moves the address n elements like jai (n * size_of(element)). it is only allowed on buffer memory.
TestPointerArithmetic :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   q := data.ints + 2;
   q += 1;
   q -= data.i;                         // a signed offset, it can be negative
   q = 1 + q;
   q = q - cast(u8) 1;
   data.i = q.*;
   data.f = (data.floats + data.u).*;
   data.v4 = (data.vectors + 1).*;
   data.f += (data.inner + 1).value;
   data.inner += 1;                     // the pointer is in buffer memory
   data.bytes -= 3;
   data.i += xx (q - data.ints);        // the number of elements between them
   data.ints[1] = (data.ints + 1).*;    // the same address as data.ints[1]
   data.ints[0] = (*data.ints[2] + 1).*;
} @mesh @1_1_1 @1_1 @triangles

TestNestedDefaults :: struct {
   inner:  TestDefaults;
   many:   [2] TestDefaults;
   scale:  f32 = 4;
   zero:   s32;
}

// a declaration without a value gets the struct defaults (recursively) or zero, like in jai.
TestDefaultInitialization :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a: TestDefaults;
   b: TestNestedDefaults;
   c: f32;
   d: f32x3;
   e: [3] s32;
   f: f32 = ---;
   g := TestNestedDefaults.{ scale = 1 };
   data.f = a.a + b.inner.c.y + b.many[1].a + b.scale + c + d.x + cast(f32) e[1] + g.inner.a;
   f = 1;
   data.f += f;
} @mesh @1_1_1 @1_1 @triangles

// a declaration inside a loop is initialized in every iteration.
TestDeclarationInLoop :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i: s32 = 0;
   while (i < 4) {
      count: s32 = 0;
      s: TestDefaults;
      zero: f32;
      count += i;
      s.a += 1;
      zero += 1;
      data.ints[i] = count;
      data.floats[i] = s.a + zero;
      i += 1;
   }
} @mesh @1_1_1 @1_1 @triangles

TestLocalConstant :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SCALE :: 3.0;
   COUNT :: 4;
   data.f *= SCALE;
   data.i = COUNT;
} @mesh @1_1_1 @1_1 @triangles

TestNestedNoArray :: struct {
   inner: TestDefaults;
   other: TestDefaults;
   scale: f32 = 4;
}

TestNestedStructData :: struct {
   values: *TestNestedNoArray;
}

// locals with struct members, copied between locals and to and from a buffer.
TestNestedStructCopies :: (o: [] TestOut, p: [] TestPrim, data: *TestNestedStructData) {
   using spirvIntrinsics;
   a: TestNestedNoArray;
   b := a;
   b.inner.a = 2;
   b.other = b.inner;
   a = b;
   data.values[0] = a;
   c := data.values[1];
   c.inner = data.values[2].other;
   data.values[3].inner = c.other;

   // arrays of structs in locals
   d: TestNestedDefaults;
   d.many[1] = d.inner;
   d.inner = d.many[0];
   data.values[4].inner = d.many[1];
} @mesh @1_1_1 @1_1 @triangles

TestArrayBuffer :: struct {
   lights:  [4] TestDefaults;
   values:  [8] f32;
   colors:  [3] f32x3;
   grid:    [2][3] s32;
   nested:  TestNestedDefaults;
}

TestArrayBufferData :: struct {
   buffer: *TestArrayBuffer;
}

// fixed arrays inside structs that are in a buffer need ArrayStride, local ones must not have it.
TestFixedArraysInBuffer :: (o: [] TestOut, p: [] TestPrim, data: *TestArrayBufferData) {
   using spirvIntrinsics;
   b := data.buffer;
   b.values[2] = b.values[1] + b.lights[3].a;
   b.colors[1] = b.colors[0];
   b.grid[1][2] = b.grid[0][1];
   b.nested.many[1].d = 3;

   // copies between buffer and local arrays
   localValues := b.values;
   localValues[0] = 1;
   b.values = localValues;

   localLights: [4] TestDefaults;
   localLights[1] = b.lights[2];
   b.lights = localLights;

   localGrid := b.grid;
   b.grid[0] = localGrid[1];

   sum: f32 = 0;
   for b.values  sum += it;
   for b.lights  sum += it.a;
   b.values[7] = sum;

   copy := b.*;
   copy.values[3] = 2;
   data.buffer[1] = copy;
} @mesh @1_1_1 @1_1 @triangles

TestArrayOut :: struct {
   weights: [2] f32;
   uv:      f32x2;
}

TestInterfaceArraysMesh :: (o: [] TestArrayOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(1, 1);
   o[0].weights[1] = data.f;
   o[0].uv = data.v2;
} @mesh @1_1_1 @1_1 @triangles

TestInterfaceArraysFragment :: (v: TestArrayOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   return f32x4.{ v.weights[0], v.weights[1], v.uv.x, 1 };
} @fragment

// the mesh outputs are Output variables, a procedure that is given one uses the variable directly (it is not a parameter of the spirv function).
// the outputs are only written, a mesh shader cant read them.
TestWriteMeshOutputs :: (o: [] TestArrayOut, v: f32x2) {
   using spirvIntrinsics;
   o[0].uv = v;
   o[1].weights[1] = v.x;
}

TestWriteAllMeshOutputs :: (o: [] TestArrayOut, i: s32, v: f32x2) -> f32 {
   using spirvIntrinsics;
   TestWriteMeshOutputs(o, v); // passed on to another procedure
   o[i] = TestArrayOut.{ .[1, 2], v };
   for * o  it.uv = v;
   return v.x;
}

// the builtin outputs are global variables, they are used directly
TestWriteBuiltinMeshOutputs :: () {
   using spirvIntrinsics;
   meshvertices[0].position = .{ 0, 0, 0, 1 };
   meshtriangles[0] = .{ 0, 1, 2 };
}

TestMeshOutputsInProcedures :: (o: [] TestArrayOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   TestWriteMeshOutputs(o, data.v2);
   TestWriteMeshOutputs(o, data.v2 * 2);
   data.f = TestWriteAllMeshOutputs(o, data.i, data.v2);
   TestWriteBuiltinMeshOutputs();
   for * o  it.weights[0] = 1;
} @mesh @1_1_1 @3_1 @triangles

// the same procedures are generated again for each entry point
TestMeshOutputsInProceduresAgain :: (o: [] TestArrayOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   TestWriteAllMeshOutputs(o, 0, data.v2);
} @mesh @1_1_1 @3_1 @triangles

// a macro parameter that is given a mesh output is the output too, like a parameter of a procedure.
TestWriteMeshOutputsMacro :: (o: [] TestArrayOut, v: f32x2) #expand {
   using spirvIntrinsics;
   o[0].uv = v;
   o[1].weights[1] = v.x;
}

TestWriteAllMeshOutputsMacro :: (o: [] TestArrayOut, i: s32, v: f32x2) #expand {
   using spirvIntrinsics;
   TestWriteMeshOutputsMacro(o, v); // passed on to another macro
   TestWriteMeshOutputs(o, v);      // and to a procedure
   o[i] = TestArrayOut.{ .[1, 2], v };
   for * o  it.uv = v;
}

// a procedure that is given a mesh output gives it to a macro
TestWriteMeshOutputsThroughMacro :: (o: [] TestArrayOut, v: f32x2) {
   using spirvIntrinsics;
   TestWriteMeshOutputsMacro(o, v);
}

TestMeshOutputsInMacros :: (o: [] TestArrayOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   TestWriteMeshOutputsMacro(o, data.v2);
   TestWriteMeshOutputsMacro(o, data.v2 * 2);
   TestWriteAllMeshOutputsMacro(o, data.i, data.v2);
   TestWriteMeshOutputsThroughMacro(o, data.v2);
} @mesh @1_1_1 @3_1 @triangles

// the struct of a stage input or output is also in a buffer. the interface variables dont have offsets, the buffer needs them (see GetInterfaceType)
TestSharedInterfaceData :: struct {
   outs:   [] TestArrayOut;
   single: TestArrayOut;
   v2:     f32x2;
}

// every call of a macro has its own expansion, so the same macro can be given a mesh output in one call and an array in a buffer in another
TestInterfaceStructInBufferMesh :: (o: [] TestArrayOut, p: [] TestPrim, data: *TestSharedInterfaceData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   TestWriteMeshOutputsMacro(o, data.v2);
   TestWriteMeshOutputsMacro(data.outs, data.v2);
   o[1] = data.outs[0];
   o[2] = data.single;
   data.single = data.outs[1];
   data.outs[2].weights[0] = data.v2.y;
} @mesh @1_1_1 @3_1 @triangles

TestInterfaceStructInBufferFragment :: (v: TestArrayOut, p: TestPrim, data: *TestSharedInterfaceData) -> f32x4 {
   using spirvIntrinsics;
   data.single = v;
   data.outs[0] = v;
   copy := v;
   return f32x4.{ copy.weights[0], v.weights[1], data.single.uv.x, 1 };
} @fragment

// a view of a fixed array points to it, so the array has to be in a buffer (see GenerateArrayViewOfFixedArray).
// a workgroup or a local array cant be viewed, a [] parameter that is given one is the array (see BindArrayArguments).
TestSumArray :: (a: [] f32) -> f32 {
   using spirvIntrinsics;
   sum: f32;
   for a  sum += it;
   return sum + a[a.count - 1];
}

TestScaleArray :: (a: [] f32, scale: f32) {
   using spirvIntrinsics;
   for * a  it.* *= scale;
   for i: 0..a.count - 1  a[i] += 1;
}

// a parameter that is given a workgroup array is given it in every call, these are only called with it
TestSumWorkgroupArray :: (a: [] f32) -> f32 {
   using spirvIntrinsics;
   return TestSumArrayAgain(a); // passed on to another procedure
}

TestSumArrayAgain :: (a: [] f32) -> f32 {
   using spirvIntrinsics;
   sum: f32;
   for a  sum += it;
   return sum + a[a.count - 1];
}

TestScaleWorkgroupArray :: (a: [] f32, scale: f32) {
   using spirvIntrinsics;
   for * a  it.* *= scale;
   for i: 0..a.count - 1  a[i] += 1;
}

TestScaleArrayMacro :: (a: [] f32, scale: f32) -> s64 #expand {
   using spirvIntrinsics;
   for * a  it.* *= scale;
   a[0] = scale;
   return a.count;
}

TestFixedArrayViewData :: struct {
   buffer: *TestFixedArrayViewBuffer;
   f:      f32;
   i:      s32;
}

TestFixedArrayViewBuffer :: struct {
   values:   [4] f32;
   matrices: [2] mat4;
}

testWorkgroupValues: [8] f32; @workgroup

TestFixedArrayViews :: (o: [] TestOut, p: [] TestPrim, data: *TestFixedArrayViewData) {
   using spirvIntrinsics;
   SetMeshOutputs(1, 1);
   b := data.buffer;

   // in a buffer: a view
   view: [] f32 = b.values;
   data.f = view[data.i] + xx view.count;
   data.f += TestSumArray(b.values);
   TestScaleArray(b.values, 2);
   data.f += xx TestScaleArrayMacro(b.values, 3);
   matrices: [] mat4 = b.matrices;
   data.f += matrices[1][0].x;

   // a workgroup array, given to a procedure (in every call) and to a macro
   TestScaleWorkgroupArray(testWorkgroupValues, 2);
   TestScaleWorkgroupArray(testWorkgroupValues, 3);
   data.f += TestSumWorkgroupArray(testWorkgroupValues);
   data.f += xx TestScaleArrayMacro(testWorkgroupValues, 3);

   // a local array, given to a macro
   local: [3] f32;
   data.f += xx TestScaleArrayMacro(local, 4);
   data.f += local[0];

   // the count of a mesh output
   data.f += xx (o.count + TestCountOutputs(o));
} @mesh @1_1_1 @1_1 @triangles

TestCountOutputs :: (o: [] TestOut) -> s64 {
   using spirvIntrinsics;
   return o.count;
}

TestMatrixArrayBuffer :: struct {
   matrices: [2] mat4;
   normals:  [2] mat3;
   grid:     [2][3] mat4;
   scale:    f32;
}

TestMatrixArrayData :: struct {
   buffer: *TestMatrixArrayBuffer;
   rows:   [] [4] f32;  // an array view of arrays
   grids:  [] [2][3] s32;
   i:      s32;
   f:      f32;
}

// a member that is an array of matrices needs ColMajor and MatrixStride like a matrix member. whole arrays are copied out of a buffer and back.
TestMatrixArraysInBuffer :: (o: [] TestOut, p: [] TestPrim, data: *TestMatrixArrayData) {
   using spirvIntrinsics;
   b := data.buffer;
   matrices := b.matrices;
   normals := b.normals;
   grid := b.grid;
   b.matrices = matrices;
   b.grid[1] = grid[0];
   b.normals[0] = b.normals[1];
   data.f = matrices[1][0].x + normals[0][1].y + grid[1][2][3].w + b.matrices[0][1].z;

   row := data.rows[1];
   data.rows[0] = row;
   data.rows[data.i][2] = 3;
   cells := data.grids[data.i];
   data.grids[0][1] = cells[0];
   for data.rows  data.f += it[0];
   data.f += row[2] + data.rows[1][3] + xx cells[1][2];
} @mesh @1_1_1 @1_1 @triangles

TEST_ALIGNMENT :: 16;

TestAlignedMembers :: struct {
   a: f32;
   b: f32x3 #align 16;
   c: f32 #align TEST_ALIGNMENT;
}

TestAlignedOuter :: struct {
   flag:  u32;
   inner: TestAlignedMembers;
}

TestAlignmentData :: struct {
   aligned: *TestAlignedMembers;
   outer:   *TestAlignedOuter;
}

// loads and stores of a whole struct use the alignment of the struct, which comes from #align of its members.
TestAlignment :: (o: [] TestOut, p: [] TestPrim, data: *TestAlignmentData) {
   using spirvIntrinsics;
   x := data.aligned[1];
   x.c = 2;
   data.aligned[0] = x;
   y := data.outer.*;
   y.inner.b = f32x3.{ 1, 2, 3 };
   data.outer[1] = y;
   data.outer.inner.a = data.aligned.b.x;
} @mesh @1_1_1 @1_1 @triangles

// vector op scalar: the scalar is broadcast to a vector
TestBroadcastFloat :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   v := data.v3;
   s := data.f;
   a := v + s;
   b := s - v;
   c := v * 2;
   d := 0.5 * v;
   e := v / s;
   f := 1 / v;
   g := mod(data.v4, 3);
   h := data.v2 - 1;
   v += s;
   v *= 2;
   v -= 0.5;
   v /= s;
   data.v3 = a + b + c + d + e + f + v;
   data.v4 = g * data.f;
   data.v2 = h;
} @mesh @1_1_1 @1_1 @triangles

TestBroadcastInt :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   i := s32x3.{ 1, 2, 3 };
   u := u32x4.{ 1, 2, 3, 4 };
   a := i + data.i;
   b := 10 - i;
   c := i * 2;
   d := u / 2;
   e := u % data.u;
   f := (u & 3) | (u ^ data.u);
   i += 1;
   u *= data.u;
   bytes := u8x2.{ 1, 2 } + data.bytes[0];
   data.ints[0] = a.x + b.y + c.z + i.x;
   data.u = d.x + e.y + f.z + u.w + bytes.y;
} @mesh @1_1_1 @1_1 @triangles

TestVectorOperators :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a := data.v4 + data.v4 * data.v4 - data.v4 / data.v4;
   b := -data.v4;
   i := s32x2.{ 1, 2 };
   j := -i + i * i - i / i % i;
   data.v4 = a + b;
   data.ints[0] = j.x;
} @mesh @1_1_1 @1_1 @triangles

TestRayBuiltinsData :: struct {
   floats: *f32;
   ints:   *s32;
   uints:  *u32;
}

// all the builtins available in a closest hit shader
TestRchitBuiltins :: (data: *TestRayBuiltinsData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin

   hitPosition := worldrayorigin + worldraydirection * raytmax;
   objectPosition := objectrayorigin + objectraydirection * raytmin;
   world := objecttoworld * f32x4.{ objectPosition.x, objectPosition.y, objectPosition.z, 1 };
   object := worldtoobject * f32x4.{ hitPosition.x, hitPosition.y, hitPosition.z, 1 };
   column := objecttoworld[3];

   data.floats[0] = world.x + object.y + column.z;
   data.ints[0] = instancecustomindex + instanceid + geometryindex + primitiveid;
   data.uints[0] = hitkind + cast(u32) incomingrayflags;
   payload.hit = true;
} @rchit

// all the builtins available in a miss shader
TestRmissBuiltins :: (data: *TestRayBuiltinsData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin

   direction := worldraydirection;
   data.floats[0] = worldrayorigin.x + direction.y + raytmin + raytmax;
   data.uints[0] = cast(u32) incomingrayflags;
   if incomingrayflags & .SkipTriangles  data.uints[1] = 1;
   payload.hit = false;
} @rmiss

// integer switches become an OpSwitch, #through is its fallthrough
TestSwitchInt :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   r: s32;
   if data.i == {
      case 1;  r = 10;
      case 2;  #through;
      case 3;  r += 20;
      case -4; r = 5;
      case;    r = 30;
   }

   // the default doesnt have to be the last case
   if data.u == {
      case 0; r += 1;
      case;   r += 2; #through;
      case 7; r += 3;
   }

   big: s64 = xx data.i;
   if big == {
      case 0x1_0000_0000; r += 8;
      case -1;            r += 9;
   }

   // break and continue are for the loop
   for 0..3 {
      if it == {
         case 1; continue;
         case 2; break;
      }
      r += 1;
   }

   data.i = r;
} @mesh @1_1_1 @1_1 @triangles

// floats and bools cant be the selector of OpSwitch. the index of the case is selected and switched on instead
TestSwitchFloatBool :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   r: s32;
   if data.f == {
      case 1.5; r += 4;
      case 2;   r += 5;
      case;     r += 6;
   }

   b := data.i > 3;
   if b == {
      case true; r += 7;
   }

   data.i = r;
} @mesh @1_1_1 @1_1 @triangles

TestMode  :: enum s32 { A; B :: 5; C; }
TestFlags :: enum_flags u32 { X; Y; Z; }
TestSmall :: enum u8 { P; Q; }

TestEnumData :: struct {
   i:     s32;
   u:     u32;
   mode:  TestMode;
   flags: TestFlags;
   small: TestSmall;
}

TestEnumDefaults :: struct {
   mode:  TestMode = .C;
   flags: TestFlags = .X | .Z;
}

TestPickMode :: (m: TestMode) -> s32 {
   using spirvIntrinsics;
   if m == .B return 1;
   return 2;
}

// an enum is its integer type. its values are constants
TestEnum :: (o: [] TestOut, p: [] TestPrim, data: *TestEnumData) {
   using spirvIntrinsics;
   m := data.mode;
   r: s32;
   if m == {
      case .A;        r = 1;
      case .B;        r = 2;
      case TestMode.C; r = 3;
   }
   if m == .C        r += 1;
   if m != TestMode.A r += 2;
   data.mode = .C;

   f := TestFlags.X | .Z;
   f |= .Y;
   if f & .Y  r += 4;   // jai casts the condition to bool
   data.flags = f;

   d: TestEnumDefaults;
   data.i = r + cast(s32) m + TestPickMode(.B) + cast(s32) d.mode;
   data.small = .Q;
   data.u = (cast(u32) data.flags) | (cast(u32) d.flags);
} @mesh @1_1_1 @1_1 @triangles

// casts to bool are comparisons with zero (or null), casts from bool select 1 or 0
TestBoolCasts :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   r: s32;
   if cast(bool) data.i      r += 1;
   if cast(bool) data.f      r += 2;
   if cast(bool) data.ints   r += 4;
   b := data.u > 3;
   r += cast(s32) b;
   data.f = cast(f32) b;
   data.u = cast(u32) (data.i == 2);
   data.i = r;
} @mesh @1_1_1 @1_1 @triangles

TEST_N       :: 4 * 2;
TEST_M       :: TEST_N + 1;
TEST_F       :: 1.5 * 2;
TEST_MASK    : u32 : 0xFFFF_FFFF;
TEST_NEG     :: -TEST_N;
TEST_SHIFTED :: 1 << 40;
TEST_HALF    :: 1.0 / TEST_N;
TEST_COLOR   :: f32x3.{ TEST_N, TEST_F, TEST_HALF };
TEST_IS_BIG  :: TEST_N > 5 && TEST_F < 4;

TestConstantDefaults :: struct {
   a: s32 = TEST_N * 3;
   b: f32 = TEST_F / 2;
   c: u32 = ~cast(u32) 0;
}

// the jai compiler doesnt fold constant expressions, the backend evaluates them so they become spirv constants
TestConstantExpressions :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   L :: 7 << 2;
   data.i = TEST_N + TEST_M + L + TEST_NEG;
   data.f = TEST_F + TEST_HALF;
   data.u = TEST_MASK ^ (TEST_MASK >> 4);
   big: u64 = TEST_SHIFTED;
   data.bytes[0] = cast,trunc(u8) 300;
   data.v3 = TEST_COLOR;
   data.v3 = f32x3.{ TEST_N, TEST_M, L };
   if TEST_IS_BIG  data.i += size_of(TestData);

   if data.i == {
      case TEST_M - 1; data.i += 1;
      case L;          data.i += 2;
   }

   d: TestConstantDefaults;
   data.i += d.a + cast(s32) d.c;
   data.f += d.b * cast(f32) TEST_N;
   x: s32 = xx (size_of(f32x4) / 4);
   data.i += x / TEST_N;
   TAPS :: 6;
   TYPED_TAPS : s32 : 6;
   k: s32 = -TEST_N;
   k += -TAPS;
   k += -TYPED_TAPS;
   for -TAPS..TAPS  k += cast(s32) it;
   for i: -TYPED_TAPS..TYPED_TAPS  k += i;
   data.i += k;
} @mesh @1_1_1 @1_1 @triangles

TestDeferHelper :: (data: *TestData) -> s32 {
   using spirvIntrinsics;
   r: s32 = 1;
   defer data.i += r;
   if data.f > 0 return r * 2;   // the value is evaluated before the defers run
   r = 5;
   return r;
}

TestDeferMacro :: (data: *TestData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   defer data.i += 1000;                   // when the macro ends
   defer,scope(caller) data.i += 2000;     // when the scope the macro is called from ends
   data.i += 1;
}

TestDeferMacroEarlyReturn :: (data: *TestData) -> s32 #expand {
   using spirvIntrinsics;
   defer data.i += 3;
   if data.f > 1 return 7;
   return 9;
}

// a deferred block is generated at every exit of its scope: the end of the block, return, break and continue
TestDefer :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   defer data.i *= 2;
   {
      defer data.i += 7;
      data.i += 1;
   }

   for 0..3 {
      defer data.ints[it] = 1;
      tmp := it * 2;
      defer { t2 := tmp; data.f += cast(f32) t2; }   // declared once even though it is generated three times
      if it == 1 continue;
      if it == 2 break;
      data.i += 1;
   }

   x := TestDeferHelper(data);
   TestDeferMacro(data);
   y := TestDeferMacroEarlyReturn(data);

   // #if is not a scope, this is run at the end of the shader
   #if true {
      defer data.i += 11;
   }

   data.i += x + y;
   if data.i > 100 return;
   data.i -= 1;
} @mesh @1_1_1 @1_1 @triangles

// defer,scope(caller) before the first return of a macro that returns early. it is reached whichever return is taken
TestDeferMacroScopedEarlyReturn :: (data: *TestData, caller := #scope_caller) -> s32 #expand {
   using spirvIntrinsics;
   defer,scope(caller) data.i += 5;
   if data.f > 1 return 7;
   return 9;
}

TestDeferScopedEarlyReturn :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   {
      x := TestDeferMacroScopedEarlyReturn(data);
      data.f = cast(f32) x;
   }
   data.i *= 3;
} @mesh @1_1_1 @1_1 @triangles

// a return from a ray tracing shader
TestRgenEarlyReturn :: (data: *TestRayBuiltinsData) {
   using spirvIntrinsics;
   defer data.uints[1] = 2;
   if launchid.x > 4 return;
   data.uints[0] = launchid.y;
} @rgen

// spirv can only break out of the innermost loop. exits to outer loops are stored in a variable and done one loop at a time (see GenerateLoopExit)
TestLabeledBreakContinue :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   for i: 0..3 {
      defer data.f += 1;
      for j: 0..3 {
         for k: 0..3 {
            if k == 1 continue j;
            if k == 2 break i;
            if j == 3 continue i;
            data.ints[k] = xx (i + j + k);
         }
         data.i += 1;
      }
      data.i += 2;
   }

   n: s32 = 0;
   while n < 10 {
      for 0..3 {
         if it == data.i  break;   // the innermost loop
         if it == 2       continue;
         n += 1;
      }
      n += 1;
   }
   data.i = n;
} @mesh @1_1_1 @1_1 @triangles

TestMacroReturnInLoop :: (x: s32) -> s32 #expand {
   using spirvIntrinsics;
   i: s32 = 0;
   while (i < 10) {
      if (i == x) return i;
      i += 1;
   }
   return -1;
}

TestMacroReturnInNestedLoops :: (data: *TestData, x: s32) -> s32 #expand {
   using spirvIntrinsics;
   for i: 0..3 {
      for j: 0..3 {
         defer data.f += 1;
         if data.ints[i * 4 + j] == x return xx (i * 4 + j);
      }
   }
   return -1;
}

// a macro with a return in a loop is a loop that is exited from inside the loop
TestMacroReturnFromLoop :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = TestMacroReturnInLoop(data.i);
   for 0..2  data.i += TestMacroReturnInNestedLoops(data, xx it);
} @mesh @1_1_1 @1_1 @triangles

TestTwoValues :: (x: s32) -> s32, f32 {
   using spirvIntrinsics;
   if x > 3 return x * 2, 1.5;
   return x, 2.0;
}

TestThreeValues :: (x: s32) -> count: s32, inner: TestInner, p: *s32 {
   using spirvIntrinsics;
   inner: TestInner;
   inner.indices.x = x;
   return x + 1, inner, null;
}

TestNamedArguments :: (a: s32, b: s32 = 7, c: f32 = 1) -> s32 {
   using spirvIntrinsics;
   return a + b + cast(s32) c;
}

// a procedure with more than one return value returns a struct of them
TestMultipleReturnValues :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a, b := TestTwoValues(data.i);
   c, inner, pointer := TestThreeValues(a);
   data.inner.* = inner;
   data.i = TestTwoValues(c);   // the first value
   data.f = b;

   u, v := 1, 2.0;
   w, z : s32 = 3, 4;
   data.i, data.f = TestTwoValues(w + z);
   w, z = z, w;   // the values are evaluated before they are stored
   data.v2.x, data.v2.y = data.v2.y, data.v2.x;

   e, f : s32;
   data.i += TestNamedArguments(1) + TestNamedArguments(1, c = 3) + TestNamedArguments(b = 2, a = w) + e + f + z;
   data.f += v + cast(f32) u;
   if pointer == null  data.i += 1;
} @mesh @1_1_1 @1_1 @triangles

TestMakeInner :: (x: s32) -> TestInner {
   using spirvIntrinsics;
   inner: TestInner;
   inner.indices.y = x;
   return inner;
}

TestGetInts :: (data: *TestData) -> *s32 {
   using spirvIntrinsics;
   return data.ints;
}

// a returned struct is converted to the decorationless copy of it when it is stored in a local variable. a returned pointer is PhysicalStorageBuffer
TestStructAndPointerReturns :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   inner := TestMakeInner(3);
   data.inner.* = TestMakeInner(4);
   data.i = TestMakeInner(5).indices.y + inner.indices.y;

   ints := TestGetInts(data);
   ints.* = 7;
   if ints != data.ints  data.i = 0;
   if data.inner != null data.inner.value = 1;
   data.ints = null;
} @mesh @1_1_1 @1_1 @triangles

TestSum   :: (a: $T, b: T) -> T { return a + b; }
TestTwice :: (x: $T) -> T { return x * 2; }

// the compiler gives the polymorphed procedures and the code #insert inserts
TestPolymorphicAndInsert :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = TestSum(data.i, 3);
   data.f = TestSum(data.f, 1.5);
   data.v3 = TestSum(data.v3, data.v3);
   data.f += TestTwice(data.f);
   #insert "data.i += 5;";
   #insert -> string { return "data.f += 2;"; };
} @mesh @1_1_1 @1_1 @triangles

TestRange :: struct { from: s32; to: s32; }

for_expansion :: (r: TestRange, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   using spirvIntrinsics;
   i := r.from;
   while i < r.to {
      defer i += 1;
      it := i;
      it_index := i - r.from;
      #scope_bind(iterators)(it, it_index);
      #insert,scope(body_scope)(break=break) body;
   }
}

// the compiler gives the expansion of for_expansion with the body inserted. a local type declaration is not a value
TestForExpansion :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   Local :: struct { a: s32; b: f32; }
   l: Local;
   r := TestRange.{ 2, data.i };
   for r {
      if it == 5 break;
      if it == 3 continue;
      l.a += it * it_index;
   }
   data.i = l.a;
} @mesh @1_1_1 @1_1 @triangles

// a return in the body of a for loop that has a for_expansion returns from the procedure, not from the for_expansion: data.f = 1 doesnt run if it returns
TestForExpansionReturn :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   defer data.u = 2;
   for TestRange.{ 0, 4 } {
      if it == data.i  return;
   }
   data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

TestReturnFromMacroLoop :: (data: *TestData) -> s32 #expand {
   using spirvIntrinsics;
   defer data.u = 3;
   for TestRange.{ 0, 4 } {
      if it == data.i  return 20;   // returns from the macro (the loop is written in it)
   }
   #insert #code { if data.ints[1] > 0  return 10; };   // so does code written in the macro
   return 30;
}

// the returns of the body of a for loop and of code inserted in a macro return from the macro they are written in
TestMacroReturnFromInsertedCode :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = TestReturnFromMacroLoop(data);
   data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

TestInsertCode :: (data: *TestData, body: Code) #expand {
   using spirvIntrinsics;
   #insert body;
   data.i = 1;
}

TestPassCode :: (data: *TestData, body: Code) #expand {
   using spirvIntrinsics;
   TestInsertCode(data, body);
   data.ints[1] = 1;
}

// code written in the procedure returns from the procedure, even if it is given through more than one macro
TestInsertedCodeReturn :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestPassCode(data, #code { if data.ints[2] > 0  return; });
   data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

// the defers of inserted code run at the end of the insert, like a block: data.i = 2, then data.i = 1
TestInsertDefer :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestInsertCode(data, #code { defer data.i = 2; data.ints[1] = 3; });
} @mesh @1_1_1 @1_1 @triangles

TestInvokerReturnMacro :: (data: *TestData) #expand {
   using spirvIntrinsics;
   defer data.u = 4;
   if data.i > 0  return,invoker;
   data.i = 7;
}

// return,invoker returns from the procedure (after the defers of the macro): data.f = 1 doesnt run if it returns
TestReturnInvoker :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestInvokerReturnMacro(data);
   data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

TestScopeMacro :: (data: *TestData) -> Scope #expand {
   using spirvIntrinsics;
   x := data.i;
   data.ints[1] = 5;
   s :: #scope_make(#scope_parent());
   #scope_bind(s)(x);
   return,macro_constant s;
}

TestConstantMacro :: (data: *TestData) -> s32 #expand {
   using spirvIntrinsics;
   data.ints[2] = 6;
   return,macro_constant 3;
}

// using a scope a macro returns (the macro runs there) and a constant a macro returns (the macro runs where the constant is declared, once)
TestMacroConstant :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   using TestScopeMacro(data);
   data.u = xx x;
   c :: TestConstantMacro(data);
   data.i = c + c;
} @mesh @1_1_1 @1_1 @triangles

TEST_TABLE        :: s32.[1, 2, 3, 4];
TEST_VECTOR_TABLE :: f32x2.[.{ 1, 2 }, .{ 3, 4 }];
TEST_INNER_TABLE  :: TestInner.[.{ 1, .{ 1, 2, 3 } }, .{ 2, .{ 4, 5, 6 } }];

// constant arrays dont exist in memory, they are put in a variable when they are indexed
TestArrayLiterals :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = TEST_TABLE[data.i] + TEST_TABLE[2] + TEST_TABLE.count;
   data.f = TEST_VECTOR_TABLE[data.i].y + TEST_INNER_TABLE[data.i].value;
   for TEST_TABLE  data.i += it;

   a := s32.[1, 2, data.i];
   a[data.i] = 3;
   b: [3] s32 = .[4, 5, 6];
   data.i += a[1] + b[data.i] + a.count;

   data.i += TestMakeInner(4).indices.y + (cast(*TestInner) data.ints).*.indices.x;
} @mesh @1_1_1 @1_1 @triangles

TestUsingBase :: struct {
   COUNT :: 4;   // a constant is not in memory, it is not a member of the spirv struct
   id:  s32;
   pos: f32x3;
}

TestUsingMid :: struct {
   using base: TestUsingBase;
   scale: f32;
}

TestUsingData :: struct {
   i:   s32;
   f:   f32;
   mid: TestUsingMid;
}

// a member of a member that is marked with using is accessed through it. using statements bring the members in scope
TestUsing :: (o: [] TestOut, p: [] TestPrim, data: *TestUsingData) {
   using spirvIntrinsics;
   m: TestUsingMid;
   m.id = 3;
   m.pos.y = 2;
   data.mid = m;
   data.i = data.mid.id + m.base.id + TestUsingBase.COUNT + m.COUNT;

   using data;
   i += 5;
   f = cast(f32) i;
   {
      using mid;
      id = 3;
      scale = 2;
      pos.x = 1;
   }

   using local: TestUsingMid;
   scale = 6;
   id = i + 1;
   mid = local;
} @mesh @1_1_1 @1_1 @triangles

TestForPointerData :: struct {
   i:      s32;
   arr:    [4] s32;
   inners: [] TestInner;
}

TestTouchInner :: (inner: *TestInner) { inner.value += 1; }

// it of a for * loop is the address of the element, it is not a variable (a pointer to a local variable cant be stored in spirv)
TestForPointer :: (o: [] TestOut, p: [] TestPrim, data: *TestForPointerData) {
   using spirvIntrinsics;
   for * data.inners {
      it.value = 3;
      it.indices.x += xx it_index;
      TestTouchInner(it);   // a pointer to buffer memory can be passed
   }
   for * data.arr  it.* += 2;

   local: [4] TestInner;
   for * local {
      it.value = xx it_index;
      it.* = it.*;
   }

   locals: [3] s32;
   for * locals      it.* = 5;
   for < * locals    data.i += it.*;
   data.i += local[1].indices.x + locals[2];
} @mesh @1_1_1 @1_1 @triangles

TestBumpFloat :: (x: *f32, amount: f32) { x.* += amount; }

// a procedure that is given a pointer passes it on, it is still the variable
TestTouchInnerTwice :: (inner: *TestInner) {
   using spirvIntrinsics;
   TestTouchInner(inner);
   TestBumpFloat(*inner.value, 2);
}

TestSumInline :: inline (v: *f32x3) -> f32 { return v.x + v.y + v.z; }

// a pointer to a local variable can be given to a procedure. the variable itself is passed,
// a pointer into it (a member, an element, the it of a for * loop) is copied to a new variable and copied back after the call
TestPointerToLocalPassed :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   inner: TestInner;
   TestTouchInner(*inner);
   TestTouchInnerTwice(*inner);
   TestBumpFloat(*inner.value, data.f);

   local: [4] TestInner;
   for * local  TestTouchInner(it);
   TestTouchInner(*local[2]);

   v := data.v3;
   data.f = inner.value + local[2].value + TestSumInline(*v);
} @mesh @1_1_1 @1_1 @triangles

TestMacroTouchInner :: (inner: *TestInner) #expand { TestTouchInner(inner); }

// a pointer parameter of a macro that is given a local can be given to a procedure
TestMacroPointerToLocalPassed :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   inner: TestInner;
   TestMacroTouchInner(*inner);
   data.f = inner.value;
} @mesh @1_1_1 @1_1 @triangles

// the same procedures are given buffer pointers in another entry point
TestBufferPointerPassed :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   TestTouchInnerTwice(data.inner);
   TestBumpFloat(*data.f, 1);
   data.f += TestSumInline(*data.v3);
} @mesh @1_1_1 @1_1 @triangles

TestComputeData :: struct {
   count:  u32;
   values: *f32;
   ids:    *u32x3;
   sum:    u32;
   big:    s64;
   small:  s32;
}

// the workgroup size note is like the one of mesh shaders. the builtins are only declared if they are used
TestCompute :: (data: *TestComputeData) {
   using spirvIntrinsics;
   index := globalinvocationid.x;
   if index >= data.count return;
   data.values[index] *= 2;
   data.ids[localinvocationindex] = workgroupid + localinvocationid + numworkgroups;
} @compute @64

// workgroup variables are shared by the invocations of a workgroup. they are not initialized
TestComputeWorkgroup :: (data: *TestComputeData) {
   using spirvIntrinsics;
   cache: [64] f32; @workgroup
   counter: u32; @workgroup

   cache[localinvocationindex] = data.values[globalinvocationid.x];
   if localinvocationindex == 0  counter = 0;
   WorkgroupBarrier();

   AtomicAdd(*counter, 1);
   WorkgroupBarrier();

   if localinvocationindex == 0 {
      total: f32 = 0;
      for cache  total += it;
      old := AtomicAdd(*data.sum, cast(u32) total);
      AtomicMax(*data.big, 5);
      AtomicMin(*data.small, -3);
      AtomicOr(*data.sum, 0x10);
      AtomicCompareExchange(*data.sum, old, counter);
      AtomicExchange(*counter, 7);
   }
} @compute @8_8

// the cost of a pixel as a heatmap: the subgroup clock at the start and at the end of the shader
TestFragmentClock :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   start := SubgroupClock();
   x: f32 = 0;
   for 0..data.i - 1  x += sin(cast(f32) it);
   cost := SubgroupClock() - start;
   heat := saturate(cast(f32) cost / 10000);
   return f32x4.{ heat, x, 1 - heat, 1 };
} @fragment

TestComputeDeviceClock :: (data: *TestComputeData) {
   using spirvIntrinsics;
   before := DeviceClock();
   data.values[globalinvocationid.x] *= 2;
   data.big = cast(s64) (DeviceClock() - before);
} @compute @64

TestFloatAtomicsData :: struct {
   sum:    f32;
   low:    f32;
   high:   f32;
   last:   f32;
   total:  f64;
   range:  f64;
}

// float add, min and max need their extensions, exchange is core. on workgroup variables and buffer memory
TestComputeFloatAtomics :: (data: *TestFloatAtomicsData) {
   using spirvIntrinsics;
   partial: f32; @workgroup

   if localinvocationindex == 0  partial = 0;
   WorkgroupBarrier();

   value := cast(f32) localinvocationindex * 0.5;
   AtomicAdd(*partial, value);
   AtomicMin(*data.low, value);
   AtomicMax(*data.high, value);
   WorkgroupBarrier();

   if localinvocationindex == 0 {
      old := AtomicAdd(*data.sum, partial);
      AtomicExchange(*data.last, old);
      AtomicAdd(*data.total, cast(f64) partial);
      AtomicMin(*data.range, -1.0);
      AtomicMax(*data.range, 1.0);
      AtomicExchange(*data.range, 0.0);
   }
} @compute @64

TestAtomicHashTableData :: struct {
   keys:    [1024] u32;
   counts:  [1024] u32;
   average: f32;
   scale:   f64;
   wide:    s64;
}

// a hash table insert. most invocations find their key with the load and dont touch the slot with the compare exchange. load and store are on every type.
// the key is published with release and read with acquire, so a reader that sees a key also sees what was written before it
TestComputeAtomicLoadStore :: (data: *TestAtomicHashTableData) {
   using spirvIntrinsics;
   inserted: u32; @workgroup
   if localinvocationindex == 0  AtomicStore(*inserted, 0);
   WorkgroupBarrier();

   key := globalinvocationid.x / 4 + 1;
   slot := key % 1024;
   while true {
      current := AtomicLoad(*data.keys[slot], .Acquire);
      if current == key  break;
      if current == 0 {
         old := AtomicCompareExchange(*data.keys[slot], 0, key, .AcquireRelease);
         if old == 0  AtomicAdd(*inserted, 1);
         if old == 0 || old == key  break;
      }
      slot = (slot + 1) % 1024;
   }
   AtomicAdd(*data.counts[slot], 1, semantics = .Relaxed);
   WorkgroupBarrier();

   if localinvocationindex == 0 {
      AtomicStore(*data.average, cast(f32) AtomicLoad(*inserted) / 64, MemorySemantics.Release);
      AtomicStore(*data.scale, AtomicLoad(*data.scale) * 2);
      AtomicStore(*data.wide, AtomicLoad(*data.wide) - 1);
      AtomicMax(*data.scale, 4.0, .Release);
      AtomicExchange(*data.wide, 0, .Acquire);
   }
} @compute @64

// a global variable has to have a note that says which memory it is in. it is declared in every shader that uses it
testGlobalCache: [64] f32; @workgroup

TestComputeGlobalWorkgroup :: (data: *TestComputeData) {
   using spirvIntrinsics;
   testGlobalCache[localinvocationindex] = data.values[globalinvocationid.x];
   WorkgroupBarrier();
   if localinvocationindex == 0  data.values[0] = testGlobalCache[63];
} @compute @64

TestSubgroupData :: struct {
   f:      f32;
   i:      s32;
   u:      u32;
   v3:     f32x3;
   mask:   u32x4;
   values: *u32;
}

// the subgroup operations, every family of them
TestSubgroups :: (data: *TestSubgroupData) {
   using spirvIntrinsics;
   active := data.values[globalinvocationid.x] > 0;
   data.u = subgroupsize + subgroupinvocationid + numsubgroups + subgroupid;
   if SubgroupElect()  data.i = 1;
   if SubgroupAll(active) || SubgroupAny(active) || SubgroupAllEqual(data.f) || SubgroupAllEqual(active)  data.i += 1;
   data.f = SubgroupBroadcast(data.f, 0) + SubgroupBroadcastFirst(data.f);

   mask := SubgroupBallot(active);
   data.mask = mask;
   data.u += SubgroupBallotBitCount(mask) + SubgroupBallotInclusiveBitCount(mask) + SubgroupBallotExclusiveBitCount(mask) + SubgroupBallotFindLSB(mask) + SubgroupBallotFindMSB(mask);
   if SubgroupInverseBallot(mask) && SubgroupBallotBitExtract(mask, 3)  data.i += 2;

   data.f += SubgroupAdd(data.f) + SubgroupMul(data.f) + SubgroupMin(data.f) + SubgroupMax(data.f);
   data.i += SubgroupInclusiveAdd(data.i) + SubgroupExclusiveMin(data.i) + SubgroupAnd(data.i) + SubgroupOr(data.i) + SubgroupXor(data.i) + SubgroupInclusiveMul(data.i);
   data.u += SubgroupExclusiveAdd(data.u) + SubgroupInclusiveMax(data.u) + SubgroupExclusiveXor(data.u) + SubgroupInclusiveAnd(data.u) + SubgroupExclusiveOr(data.u);
   data.v3 = SubgroupAdd(data.v3) + SubgroupShuffle(data.v3, 1) + SubgroupShuffleXor(data.v3, 1) + SubgroupShuffleUp(data.v3, 1) + SubgroupShuffleDown(data.v3, 1);
   if SubgroupAnd(active) || SubgroupInclusiveOr(active) || SubgroupExclusiveXor(active)  data.i += 3;
   SubgroupBarrier();
} @compute @64

TestSubgroupQuads :: (data: *TestSubgroupData) {
   using spirvIntrinsics;
   active := data.values[globalinvocationid.x] > 0;
   data.f = SubgroupQuadBroadcast(data.f, 3) + SubgroupQuadSwapHorizontal(data.f) + SubgroupQuadSwapVertical(data.f) + SubgroupQuadSwapDiagonal(data.f);
   data.v3 = SubgroupQuadBroadcast(data.v3, 0) + SubgroupQuadSwapHorizontal(data.v3);
   data.i += SubgroupQuadSwapVertical(data.i);
   data.mask = SubgroupQuadSwapDiagonal(data.mask);
   if SubgroupQuadSwapHorizontal(active) && SubgroupQuadBroadcast(active, 1)  data.u += 1;
   if SubgroupQuadAny(active) && !SubgroupQuadAll(active)  data.u += 2;
} @compute @64

// if one of the 4 pixels needs the texture all of them sample it, so the lod is right. the result is the average of the quad
TestFragmentQuads :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   color: f32x4;
   if SubgroupQuadAny(v.uv.x > 0.5)  color = ImageSample(images[0], samplers[0], v.uv);
   color = (color + SubgroupQuadSwapHorizontal(color)) * 0.5;
   return (color + SubgroupQuadSwapVertical(color)) * 0.5;
} @fragment

// a ballot compacts the visible ones (the usual way to cull in a mesh shader)
TestMeshSubgroups :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   visible := data.floats[localinvocationindex] > 0;
   mask := SubgroupBallot(visible);
   index := SubgroupBallotExclusiveBitCount(mask);
   if visible  data.ints[index] = cast(s32) localinvocationindex;
   if SubgroupElect()  data.i = cast(s32) SubgroupBallotBitCount(mask);
} @mesh @32 @1_1 @triangles

// mesh shaders have workgroups too
TestMeshWorkgroup :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   shared: [32] s32; @workgroup
   shared[localinvocationindex] = data.ints[globalinvocationid.x];
   WorkgroupBarrier();
   data.i = shared[(localinvocationindex + 1) % 32];
} @mesh @32_1_1 @1_1 @triangles

TestIntrinsicData :: struct {
   f:  f32;
   v2: f32x2;
   v3: f32x3;
   v4: f32x4;
   i:  s32;
   u:  u32;
   iv: s32x3;
   uv: u32x2;
   m2: mat2;
   m3: mat3;
   m4: mat4;
}

// the math intrinsics have the names of hlsl. every overload of them
TestHlslIntrinsics :: (data: *TestIntrinsicData) {
   using spirvIntrinsics;
   f := data.f;
   v3 := data.v3;
   v4 := data.v4;

   data.f = sin(f) + cos(f) + tan(f) + asin(f) + acos(f) + atan(f) + atan2(f, 2) + sqrt(f) + inversesqrt(f) + pow(f, 2);
   data.f += exp(f) + exp2(f) + log(f) + log2(f) + abs(f) + sign(f) + floor(f) + ceil(f) + round(f) + trunc(f) + frac(f);
   data.f += min(f, 1) + max(f, 2) + clamp(f, 0, 1) + saturate(f) + lerp(f, 2, 0.5) + step(0.5, f) + smoothstep(0, 1, f);
   if isnan(f) || isinf(f)  data.f = 0;
   if any(isnan(data.v2)) || any(isnan(v3)) || any(isnan(v4)) || any(isinf(data.v2)) || any(isinf(v3)) || any(isinf(v4))  data.f = 0;
   if any(data.v2 > 1) || any(v3 < f) || any(1 >= v4)  data.f = 0;
   if all(data.v2 == data.v2) && all(v3 != v3) && all(v4 <= 1)  data.f = 1;

   // a scalar given to a vector parameter is made a vector (clamp(v, 0, 1))
   data.v3 = sin(v3) + abs(v3) + min(v3, v3) + clamp(v3, 0, 1) + clamp(v3, v3, v3) + saturate(v3) + lerp(v3, v3, 0.5) + step(0.5, v3) + smoothstep(0, 1, v3);

   data.f += dot(v3, v3) + length(v3) + distance(v3, v3) + dot(v4, v4) + length(data.v2);
   data.v3 = cross(v3, v3) + normalize(v3) + reflect(v3, v3) + refract(v3, v3, 1.5);

   data.i = abs(data.i) + sign(data.i) + min(data.i, 3) + max(data.i, 4) + clamp(data.i, 0, 10);
   data.iv = abs(data.iv) + clamp(data.iv, 0, 5);
   data.uv = min(data.uv, data.uv) + clamp(data.uv, 1, 2);
   data.i += dot(data.iv, data.iv);
   data.u += dot(data.uv, data.uv);
   data.u = max(data.u, 3);

   data.m4 = mul(data.m4, inverse(data.m4));
   data.m3 = transpose(data.m3);
   data.m2 = outerproduct(data.v2, data.v2);
   data.m3 = mul(data.m3, outerproduct(data.v3, data.v3));
   data.m4 = outerproduct(data.v4, data.v4);
   data.f  = sinh(data.f) + cosh(data.f) + tanh(data.f) + asinh(data.f) + acosh(data.f) + atanh(data.f) + ldexp(data.f, data.i);
   data.v3 = sinh(data.v3) + cosh(data.v3) + tanh(data.v3) + asinh(data.v3) + acosh(data.v3) + atanh(data.v3) + ldexp(data.v3, data.iv);
   fraction, whole := modf(data.v3);
   mantissa, exponent := frexp(data.f);
   data.v3 = fraction + whole + modf(data.v3);
   data.f  = ldexp(mantissa, exponent) + frexp(data.f);
   data.f += determinant(data.m2) + determinant(data.m3) + determinant(data.m4);
   data.v4 = mul(data.m4, v4) + mul(v4, data.m4);   // column vector and row vector
   data.v2 = mul(data.m2, data.v2);
} @compute @1

// the bits of integers, bitcasts and packing
TestBitIntrinsics :: (data: *TestIntrinsicData) {
   using spirvIntrinsics;
   data.u = asuint(data.f) + asuint(data.i) + BitCount(data.u) + BitReverse(data.u) + FindLSB(data.u) + FindMSB(data.u);
   data.i = asint(data.f) + asint(data.u) + FindMSB(data.i) + FindLSB(data.i) + BitCount(data.i) + BitReverse(data.i);
   data.f = asfloat(data.u) + asfloat(data.i);
   data.uv = asuint(data.v2) + BitCount(data.uv);
   data.iv = asint(data.v3) + FindMSB(data.iv);
   data.u += BitFieldExtract(data.u, 8, 4) + BitFieldInsert(data.u, 3, data.i, 2);
   data.i += BitFieldExtract(data.i, 8, 4) + BitFieldInsert(data.i, -3, data.i, 2);
   data.uv = BitFieldExtract(data.uv, 4, data.i) + BitFieldInsert(data.uv, data.uv, 16, 16);
   data.iv = BitFieldExtract(data.iv, 4, data.i) + BitFieldInsert(data.iv, data.iv, 16, 16);
   data.v4 = unpackunorm4x8(packunorm4x8(data.v4)) + unpacksnorm4x8(packsnorm4x8(data.v4));
   data.v2 = unpackhalf2x16(packhalf2x16(data.v2)) + unpackunorm2x16(packunorm2x16(data.v2)) + unpacksnorm2x16(packsnorm2x16(data.v2));
} @compute @1

TestFragmentSubgroups :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   lanes := cast(f32) subgroupsize;
   return f32x4.{ SubgroupAdd(v.uv.x) / lanes, cast(f32) subgroupinvocationid, SubgroupMax(v.uv.y), 1 };
} @fragment

// the fragment builtins that are read and the ones that are written
TestFragmentBuiltinsReadWrite :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   fragdepth = barycoord.x * 0.5 + barycoordnoperspective.y * 0.5;
   samplemask = samplemaskin & 1;
   return f32x4.{ cast(f32) primitiveid, barycoord.x, barycoord.y, fragdepth };
} @fragment

// derivatives only exist in fragment shaders
TestHlslDerivatives :: (v: TestOut, p: TestPrim, data: *TestIntrinsicData) -> f32x4 {
   using spirvIntrinsics;
   data.f = ddx(data.f) + ddy(data.f) + fwidth(data.f);
   return fwidth(data.v4) + ddx(data.v4);
} @fragment

// the normal of the triangle and a line that is antialiased, from the derivatives of the pixel itself
TestFineAndCoarseDerivatives :: (v: TestOut, p: TestPrim, data: *TestIntrinsicData) -> f32x4 {
   using spirvIntrinsics;
   position := f32x3.{ v.uv.x, v.uv.y, v.uv.x * v.uv.y };
   normal := normalize(cross(ddxfine(position), ddyfine(position)));
   line := smoothstep(0, fwidthfine(v.uv.x), v.uv.x);
   data.f = ddxcoarse(v.uv.x) + ddycoarse(v.uv.y) + fwidthcoarse(v.uv.x);
   return f32x4.{ normal.x, normal.y, normal.z, line } + ddxcoarse(data.v4);
} @fragment

// discard() lets the invocation keep running as a helper (derivatives stay valid). the fragment builtins are only declared if they are used
TestFragmentDiscardAndBuiltins :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   c := f32x4.{ v.uv.x, v.uv.y, 0, 1 };
   if c.w < data.f  discard();
   if !frontfacing  c.x = 1;
   if helperinvocation  c.y = 0; // Volatile, so it is true after the discard()
   c.z = fragcoord.x + cast(f32) sampleid;
   return c;
} @fragment

TestLinePrimitive :: struct { id: s32; }

// the primitive indices of the topology of the mesh shader: meshpoints, meshlines or meshtriangles
TestMeshLines :: (o: [] TestOut, p: [] TestLinePrimitive, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(2, 1);
   meshvertices[0].position = .{ 0, 0, 0, 1 };
   meshvertices[1].position = .{ 1, 1, 0, 1 };
   meshlines[0] = .{ 0, 1 };
   p[0].id = 3;
} @mesh @1 @2_1 @lines

TestMeshPoints :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(1, 1);
   meshvertices[0].position = .{ 0, 0, 0, 1 };
   meshvertices[0].pointSize = 4;
   meshpoints[0] = 0;
} @mesh @1 @1_1 @points

TestTextureData :: struct {
   image:   s32;
   depth:   s32;
   storage: s32;
   sampler: s32;
   f:       f32;
   size:    s32x2;
   count:   s32;
}

TestTextureFunctions :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   c := ImageSampleBias(images[data.image], samplers[data.sampler], v.uv, 0.5);
   c += ImageSampleGrad(images[data.image], samplers[data.sampler], v.uv, ddx(v.uv), ddy(v.uv));
   c += ImageGather(images[data.image], samplers[data.sampler], v.uv, 1);   // the component must be a constant
   c.x += ImageSampleDref(images[data.depth], samplers[data.sampler], v.uv, 0.5) + ImageSampleDrefLod(images[data.depth], samplers[data.sampler], v.uv, 0.5, 0);
   c += ImageFetch(images[data.image], .{ 1, 2 }, 0);
   data.size = ImageQuerySizeLod(images[data.image], 0) + ImageQuerySize(images[data.storage]);
   data.count = ImageQueryLevels(images[data.image]) + ImageFetchs32(images[data.image], data.size, 1).x;
   c += ImageRead(images[data.storage], data.size);
   return c;
} @fragment

// the indices in the heaps instead of the heap accesses. the indices are u32, the s32 ones are cast.
TestTextureIndexFunctions :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   image   := cast(u32) data.image;
   sampler := cast(u32) data.sampler;
   c := ImageSampleBias(image, sampler, v.uv, 0.5);
   c += ImageSampleGrad(image, sampler, v.uv, ddx(v.uv), ddy(v.uv));
   c += ImageGather(image, sampler, v.uv, 2);
   c.x += ImageSampleDref(cast(u32) data.depth, sampler, v.uv, 0.5) + ImageSampleDrefLod(cast(u32) data.depth, sampler, v.uv, 0.5, 0);
   c += ImageFetch(image, .{ 1, 2 }, 0);
   data.size = ImageQuerySizeLod(image, 0) + ImageQuerySize(cast(u32) data.storage);
   data.count = ImageQueryLevels(image) + ImageFetchs32(image, data.size, 1).x;
   c += ImageRead(cast(u32) data.storage, data.size);
   return c;
} @fragment

TestTextureNamedArguments :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   c := ImageSample(uv = v.uv, sampler = samplers[data.sampler], image = images[data.image]);
   c += ImageSampleLod(lod = data.f, uv = v.uv, image = images[data.image], sampler = samplers[data.sampler]);
   c += ImageSampleGrad(images[data.image], samplers[data.sampler], ddy = ddy(v.uv), ddx = ddx(v.uv), uv = v.uv);
   c += ImageSample(uv = v.uv, samplerIndex = cast(u32) data.sampler, imageIndex = cast(u32) data.image);
   return c;
} @fragment

// the operands of a sampling function can branch (&& and ||). spirv requires the sampled image to be in the block it is used in, so it is made after them
TestTextureBranchingOperands :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   c := ImageSampleBias(images[data.image], samplers[data.sampler], v.uv, cast(f32) (data.f > 0 && data.count > 0));
   c += ImageSampleLod(images[data.image], samplers[data.sampler], v.uv, cast(f32) (data.f > 0 || data.count > 0));
   c += ImageSample(images[data.image], samplers[data.sampler], ifx data.f > 0 && data.count > 0 then v.uv else ddx(v.uv));
   c.x += ImageSampleDrefLod(images[data.depth], samplers[data.sampler], v.uv, 0.5, cast(f32) (data.count > 0 && data.f > 1));
   return c;
} @fragment

// 3D, cube and 2D array images. the name of the 2D function + 3D, Cube or Array
TestTextureKinds :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   uvw := f32x3.{ v.uv.x, v.uv.y, data.f };
   c := ImageSample3D(images[data.image], samplers[data.sampler], uvw);
   c += ImageSampleLod3D(images[data.image], samplers[data.sampler], uvw, 1) + ImageSampleBias3D(images[data.image], samplers[data.sampler], uvw, 0.5);
   c += ImageSampleGrad3D(images[data.image], samplers[data.sampler], uvw, ddx(uvw), ddy(uvw));
   c += ImageFetch3D(images[data.image], .{ 1, 2, 3 }, 0);

   c += ImageSampleCube(images[data.image], samplers[data.sampler], uvw) + ImageSampleLodCube(images[data.image], samplers[data.sampler], uvw, 2);
   c += ImageSampleBiasCube(images[data.image], samplers[data.sampler], uvw, 1) + ImageSampleGradCube(images[data.image], samplers[data.sampler], uvw, ddx(uvw), ddy(uvw));
   c += ImageGatherCube(images[data.image], samplers[data.sampler], uvw, 0);
   c.x += ImageSampleDrefCube(images[data.depth], samplers[data.sampler], uvw, 0.5) + ImageSampleDrefLodCube(images[data.depth], samplers[data.sampler], uvw, 0.5, 0);

   c += ImageSampleArray(images[data.image], samplers[data.sampler], v.uv, 2) + ImageSampleLodArray(images[data.image], samplers[data.sampler], v.uv, 2, 1);
   c += ImageSampleBiasArray(images[data.image], samplers[data.sampler], v.uv, 2, 0.5) + ImageSampleGradArray(images[data.image], samplers[data.sampler], v.uv, 2, ddx(v.uv), ddy(v.uv));
   c += ImageGatherArray(images[data.image], samplers[data.sampler], v.uv, 1, 3);
   c.x += ImageSampleDrefArray(images[data.depth], samplers[data.sampler], v.uv, 1, 0.5) + ImageSampleDrefLodArray(images[data.depth], samplers[data.sampler], v.uv, 1, 0.5, 0);
   c += ImageFetchArray(images[data.image], .{ 1, 2 }, 3, 0);

   size3 := ImageQuerySizeLod3D(images[data.image], 0) + ImageQuerySizeLodArray(images[data.image], 0);
   data.size = ImageQuerySizeLodCube(images[data.image], 0) + s32x2.{ size3.x, size3.z };
   data.count = ImageQueryLevels3D(images[data.image]) + ImageQueryLevelsCube(images[data.image]) + ImageQueryLevelsArray(images[data.image]);
   c += ImageSampleCube(cast(u32) data.image, cast(u32) data.sampler, uvw);   // the indices in the heaps
   return c;
} @fragment

// the lod that ImageSample would use, and the depth compare of 4 texels
TestImageQueryLodAndDrefGather :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   uvw := f32x3.{ v.uv.x, v.uv.y, data.f };
   lod := ImageQueryLod(images[data.image], samplers[data.sampler], v.uv);
   lod += ImageQueryLod3D(images[data.image], samplers[data.sampler], uvw) + ImageQueryLodCube(images[data.image], samplers[data.sampler], uvw);
   lod += ImageQueryLodArray(images[data.image], samplers[data.sampler], v.uv);
   lod += ImageQueryLod(cast(u32) data.image, cast(u32) data.sampler, v.uv);   // the indices in the heaps

   // ImageSample with a lod that is sharper than the automatic one
   c := ImageSampleLod(images[data.image], samplers[data.sampler], v.uv, max(lod.x - 1, 0.0));

   c += ImageDrefGather(images[data.depth], samplers[data.sampler], v.uv, 0.5);
   c += ImageDrefGatherCube(images[data.depth], samplers[data.sampler], uvw, 0.5) + ImageDrefGatherArray(images[data.depth], samplers[data.sampler], v.uv, 2, 0.5);
   c += ImageDrefGather(cast(u32) data.depth, cast(u32) data.sampler, v.uv, cast(f32) (data.f > 0 && data.count > 0));
   return c;
} @fragment

// ImageDrefGather doesnt need derivatives, so it is in every stage
TestComputeDrefGather :: (data: *TestTextureData) {
   using spirvIntrinsics;
   uv := f32x2.{ cast(f32) globalinvocationid.x, cast(f32) globalinvocationid.y } / 64;
   lit := ImageDrefGather(images[data.depth], samplers[data.sampler], uv, data.f);
   data.f = (lit.x + lit.y + lit.z + lit.w) * 0.25;
} @compute @8_8

// multisampled 2D images: one sample of a texel. the sample index takes the place of the lod
TestTexelFetchMultisampled :: (data: *TestTextureData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   c := f32x4.{};
   for 0..3  c += ImageFetchMS(images[data.image], coordinate, xx it);
   c += ImageFetchMS(cast(u32) data.image, coordinate, data.count);   // the index in the heap
   data.count = ImageFetchMSs32(images[data.depth], coordinate, 2).x;
   data.size = ImageQuerySizeMS(images[data.image]) + ImageQuerySizeMS(cast(u32) data.depth);
   data.count += ImageQuerySamples(images[data.image]) + ImageQuerySamples(cast(u32) data.depth);
   data.f = c.x;
} @compute @8_8

TestStorageImageOffsetReadWrite :: (data: *TestTextureData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   ImageWrite(cast(u32) data.storage, coordinate, ImageRead(cast(u32) data.storage, coordinate));
} @compute @8_8

// signed and unsigned integer images, by the heap and by the index in it. the type of the texel is the type of the image
TestStorageImageIntegers :: (data: *TestTextureData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   signed := ImageReads32(images[data.storage], coordinate);
   ImageWrite(images[data.storage], coordinate, signed - 1);
   unsigned := ImageReadu32(cast(u32) data.image, coordinate);
   ImageWrite(cast(u32) data.image, coordinate, unsigned + 1);
   ImageWrite(images[data.image], coordinate, u32x4.{ 1, 0, 0, 0 });
   data.count = signed.x + ImageReads32(cast(u32) data.storage, coordinate).y + cast(s32) ImageReadu32(images[data.image], coordinate).z;
} @compute @8_8

TestImageAtomicsData :: struct {
   signed:     u32; // the images, by their format: R32_SINT, R32_UINT, R64_SINT, R64_UINT, R32_SFLOAT
   unsigned:   u32;
   signed64:   u32;
   unsigned64: u32;
   floating:   u32;
   s:          s32;
   u:          u32;
   s64_:       s64;
   u64_:       u64;
   f:          f32;
}

// the atomics on the texels of an image, by the heap and by the index in it. the type of the value is the type of the image
TestImageAtomics :: (data: *TestImageAtomicsData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };

   s := data.s;
   ImageAtomicStore(images[data.signed], coordinate, s);
   s += ImageAtomicAdd(images[data.signed], coordinate, s);
   s += ImageAtomicAdd(images[data.signed], coordinate, (1).(s32));
   s += ImageAtomicMin(images[data.signed], coordinate, s);
   s += ImageAtomicMax(images[data.signed], coordinate, s);
   s += ImageAtomicAnd(images[data.signed], coordinate, s);
   s += ImageAtomicOr(images[data.signed], coordinate, s);
   s += ImageAtomicXor(images[data.signed], coordinate, s);
   s += ImageAtomicExchange(images[data.signed], coordinate, s);
   s += ImageAtomicCompareExchange(images[data.signed], coordinate, s, s + 1);
   data.s = s + ImageAtomicLoads32(images[data.signed], coordinate);

   u := data.u;
   ImageAtomicStore(data.unsigned, coordinate, u);
   u += ImageAtomicAdd(data.unsigned, coordinate, u);
   u += ImageAtomicAdd(data.unsigned, .{ 1, 2 }, (1).(u32));
   u += ImageAtomicMin(data.unsigned, coordinate, u);
   u += ImageAtomicMax(data.unsigned, coordinate, u);
   u += ImageAtomicAnd(data.unsigned, coordinate, u);
   u += ImageAtomicOr(data.unsigned, coordinate, u);
   u += ImageAtomicXor(data.unsigned, coordinate, u);
   u += ImageAtomicExchange(data.unsigned, coordinate, u);
   u += ImageAtomicCompareExchange(data.unsigned, coordinate, u, u + 1);
   data.u = u + ImageAtomicLoadu32(data.unsigned, coordinate);
} @compute @8_8

// the semantics, by the heap and by the index. the same image is read without an atomic too, it is another OpTypeImage
TestImageAtomicSemantics :: (data: *TestImageAtomicsData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   data.u  = ImageAtomicLoadu32(images[data.unsigned], coordinate, .Acquire);
   data.u += ImageAtomicLoadu32(data.unsigned, coordinate, .Acquire);
   data.u += ImageAtomicAdd(images[data.unsigned], coordinate, data.u, .AcquireRelease);
   data.u += ImageAtomicAdd(data.unsigned, coordinate, data.u, semantics = MemorySemantics.AcquireRelease);
   data.u += ImageAtomicCompareExchange(images[data.unsigned], coordinate, data.u, (0).(u32), .AcquireRelease);
   data.u += ImageAtomicCompareExchange(data.unsigned, coordinate, data.u, (0).(u32), .Release);
   ImageAtomicStore(images[data.unsigned], coordinate, data.u, .Release);
   ImageAtomicStore(data.unsigned, coordinate, data.u, .Release);
   data.u += ImageReadu32(data.unsigned, coordinate).x;
} @compute @8_8

// Int64ImageEXT
TestImageAtomics64 :: (data: *TestImageAtomicsData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };

   s := data.s64_;
   ImageAtomicStore(images[data.signed64], coordinate, s);
   s += ImageAtomicAdd(images[data.signed64], coordinate, s);
   s += ImageAtomicMin(images[data.signed64], coordinate, s);
   s += ImageAtomicMax(images[data.signed64], coordinate, s);
   s += ImageAtomicAnd(images[data.signed64], coordinate, s);
   s += ImageAtomicOr(images[data.signed64], coordinate, s);
   s += ImageAtomicXor(images[data.signed64], coordinate, s);
   s += ImageAtomicExchange(images[data.signed64], coordinate, s);
   s += ImageAtomicCompareExchange(images[data.signed64], coordinate, s, s + 1);
   data.s64_ = s + ImageAtomicLoads64(images[data.signed64], coordinate);

   u := data.u64_;
   ImageAtomicStore(data.unsigned64, coordinate, u);
   u += ImageAtomicAdd(data.unsigned64, coordinate, u);
   u += ImageAtomicMin(data.unsigned64, coordinate, u);
   u += ImageAtomicMax(data.unsigned64, coordinate, u);
   u += ImageAtomicAnd(data.unsigned64, coordinate, u);
   u += ImageAtomicOr(data.unsigned64, coordinate, u);
   u += ImageAtomicXor(data.unsigned64, coordinate, u);
   u += ImageAtomicExchange(data.unsigned64, coordinate, u);
   u += ImageAtomicCompareExchange(data.unsigned64, coordinate, u, u + 1);
   data.u64_ = u + ImageAtomicLoadu64(data.unsigned64, coordinate);
} @compute @8_8

// add, min and max of floats are extensions
TestImageAtomicsFloat :: (data: *TestImageAtomicsData) {
   using spirvIntrinsics;
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   f := data.f;
   ImageAtomicStore(images[data.floating], coordinate, f);
   f += ImageAtomicAdd(images[data.floating], coordinate, f);
   f += ImageAtomicMin(images[data.floating], coordinate, 0.5);
   f += ImageAtomicMax(data.floating, coordinate, f);
   f += ImageAtomicExchange(data.floating, coordinate, f);
   data.f = f + ImageAtomicLoad(images[data.floating], coordinate) + ImageAtomicLoad(data.floating, coordinate);
} @compute @8_8

// the image functions on images that are not 2D. each kind is an image of its own
TestImageKindsData :: struct {
   result:  f32x4;
   i:       s32x4;
   u:       u32x4;
   size:    s32x3;
   f:       f32;
   sampler: u32;
   images:  [16] u32;
}

TestImage1D :: (v: TestOut, p: TestPrim, data: *TestImageKindsData) -> f32x4 {
   using spirvIntrinsics;
   image := data.images[0];
   color := ImageSample1D(images[image], samplers[data.sampler], v.uv.x);
   color += ImageSampleLod1D(images[image], samplers[data.sampler], v.uv.x, 1);
   color += ImageSampleBias1D(image, data.sampler, v.uv.x, 0.5);
   color += ImageSampleGrad1D(images[image], samplers[data.sampler], v.uv.x, ddx(v.uv.x), ddy(v.uv.x));
   color.xy = color.xy + ImageQueryLod1D(images[image], samplers[data.sampler], v.uv.x);
   color += ImageFetch1D(images[image], 3, 0);
   data.size.x = ImageQuerySizeLod1D(images[image], 0) + ImageQueryLevels1D(images[image]);
   return color;
} @fragment

// the texel offsets: Offset before the kind, the last argument is the offset. it must be a constant
TestTextureOffsets :: (v: TestOut, p: TestPrim, data: *TestTextureData) -> f32x4 {
   using spirvIntrinsics;
   LEFT :: s32x2.{ -1, 0 };
   image, depth, s := cast(u32) data.image, cast(u32) data.depth, cast(u32) data.sampler;

   c := ImageSampleOffset(images[image], samplers[s], v.uv, .{ 1, 0 }) + ImageSampleOffset(image, s, v.uv, .{ 1, 0 });
   c += ImageSampleLodOffset(images[image], samplers[s], v.uv, data.f, LEFT) + ImageSampleLodOffset(image, s, v.uv, 0, LEFT);
   c += ImageSampleBiasOffset(images[image], samplers[s], v.uv, 0.5, .{ -8, 7 }) + ImageSampleBiasOffset(image, s, v.uv, 0.5, offset = .{ -8, 7 });
   c += ImageSampleGradOffset(images[image], samplers[s], v.uv, ddx(v.uv), ddy(v.uv), .{}) + ImageSampleGradOffset(image, s, v.uv, ddx(v.uv), ddy(v.uv), .{ y = 2 });
   c += ImageGatherOffset(images[image], samplers[s], v.uv, 1, .{ 2, 3 }) + ImageGatherOffset(image, s, v.uv, 2, .{ 2, 3 });
   c += ImageDrefGatherOffset(images[depth], samplers[s], v.uv, 0.5, .{ 2, 3 }) + ImageDrefGatherOffset(depth, s, v.uv, 0.5, .{ 2, 3 });
   c.x += ImageSampleDrefOffset(images[depth], samplers[s], v.uv, 0.5, .{ 1, 1 }) + ImageSampleDrefOffset(depth, s, v.uv, 0.5, .{ 1, 1 });
   c.y += ImageSampleDrefLodOffset(images[depth], samplers[s], v.uv, 0.5, 0, .{ 1, 1 }) + ImageSampleDrefLodOffset(depth, s, v.uv, 0.5, 0, .{ 1, 1 });

   // a branch in an operand before the offset
   c += ImageSampleLodOffset(images[image], samplers[s], v.uv, cast(f32) (data.f > 0 && data.count > 0), .{ 1, 0 });
   return c;
} @fragment

TestTextureOffsetKinds :: (v: TestOut, p: TestPrim, data: *TestImageKindsData) -> f32x4 {
   using spirvIntrinsics;
   s := data.sampler;
   u := v.uv.x;
   uvw := f32x3.{ v.uv.x, v.uv.y, data.f };

   image := data.images[0];
   c := ImageSampleOffset1D(images[image], samplers[s], u, -1) + ImageSampleOffset1D(image, s, u, 1);
   c += ImageSampleLodOffset1D(images[image], samplers[s], u, 0, 2) + ImageSampleLodOffset1D(image, s, u, 0, 2);
   c += ImageSampleBiasOffset1D(images[image], samplers[s], u, 0.5, 3) + ImageSampleBiasOffset1D(image, s, u, 0.5, 3);
   c += ImageSampleGradOffset1D(images[image], samplers[s], u, ddx(u), ddy(u), 4) + ImageSampleGradOffset1D(image, s, u, ddx(u), ddy(u), 4);

   image = data.images[1];
   c += ImageSampleOffset3D(images[image], samplers[s], uvw, .{ 1, 2, 3 }) + ImageSampleOffset3D(image, s, uvw, .{ 1, 2, 3 });
   c += ImageSampleLodOffset3D(images[image], samplers[s], uvw, 0, .{ 1, 2, 3 }) + ImageSampleLodOffset3D(image, s, uvw, 0, .{ 1, 2, 3 });
   c += ImageSampleBiasOffset3D(images[image], samplers[s], uvw, 0.5, .{ 1, 2, 3 }) + ImageSampleBiasOffset3D(image, s, uvw, 0.5, .{ 1, 2, 3 });
   c += ImageSampleGradOffset3D(images[image], samplers[s], uvw, ddx(uvw), ddy(uvw), .{ 1, 2, 3 }) + ImageSampleGradOffset3D(image, s, uvw, ddx(uvw), ddy(uvw), .{ 1, 2, 3 });

   image = data.images[2];
   c += ImageSampleOffsetArray(images[image], samplers[s], v.uv, 1, .{ 1, 2 }) + ImageSampleOffsetArray(image, s, v.uv, 1, .{ 1, 2 });
   c += ImageSampleLodOffsetArray(images[image], samplers[s], v.uv, 1, 0, .{ 1, 2 }) + ImageSampleLodOffsetArray(image, s, v.uv, 1, 0, .{ 1, 2 });
   c += ImageSampleBiasOffsetArray(images[image], samplers[s], v.uv, 1, 0.5, .{ 1, 2 }) + ImageSampleBiasOffsetArray(image, s, v.uv, 1, 0.5, .{ 1, 2 });
   c += ImageSampleGradOffsetArray(images[image], samplers[s], v.uv, 1, ddx(v.uv), ddy(v.uv), .{ 1, 2 }) + ImageSampleGradOffsetArray(image, s, v.uv, 1, ddx(v.uv), ddy(v.uv), .{ 1, 2 });
   c += ImageGatherOffsetArray(images[image], samplers[s], v.uv, 1, 2, .{ 1, 2 }) + ImageGatherOffsetArray(image, s, v.uv, 1, 2, .{ 1, 2 });

   depth := data.images[3];
   c += ImageDrefGatherOffsetArray(images[depth], samplers[s], v.uv, 1, 0.5, .{ 1, 2 }) + ImageDrefGatherOffsetArray(depth, s, v.uv, 1, 0.5, .{ 1, 2 });
   c.x += ImageSampleDrefOffsetArray(images[depth], samplers[s], v.uv, 1, 0.5, .{ 1, 2 }) + ImageSampleDrefOffsetArray(depth, s, v.uv, 1, 0.5, .{ 1, 2 });
   c.y += ImageSampleDrefLodOffsetArray(images[depth], samplers[s], v.uv, 1, 0.5, 0, .{ 1, 2 }) + ImageSampleDrefLodOffsetArray(depth, s, v.uv, 1, 0.5, 0, .{ 1, 2 });

   data.i  = ImageSampleOffsets32(images[data.images[4]], samplers[s], v.uv, .{ 1, 2 })             + ImageSampleOffsets32(data.images[4], s, v.uv, .{ 1, 2 });
   data.i += ImageSampleOffset1Ds32(images[data.images[5]], samplers[s], u, 1)                      + ImageSampleOffset1Ds32(data.images[5], s, u, 1);
   data.i += ImageSampleOffset3Ds32(images[data.images[6]], samplers[s], uvw, .{ 1, 2, 3 })         + ImageSampleOffset3Ds32(data.images[6], s, uvw, .{ 1, 2, 3 });
   data.i += ImageSampleOffsetArrays32(images[data.images[7]], samplers[s], v.uv, 1, .{ 1, 2 })     + ImageSampleOffsetArrays32(data.images[7], s, v.uv, 1, .{ 1, 2 });
   return c;
} @fragment

TestImageCubeArray :: (v: TestOut, p: TestPrim, data: *TestImageKindsData) -> f32x4 {
   using spirvIntrinsics;
   image, depth := data.images[0], data.images[1];
   direction := f32x3.{ v.uv.x, v.uv.y, 1 };
   color := ImageSampleCubeArray(images[image], samplers[data.sampler], direction, 1);
   color += ImageSampleLodCubeArray(image, data.sampler, direction, 1, 2);
   color += ImageSampleBiasCubeArray(images[image], samplers[data.sampler], direction, 1, 0.5);
   color += ImageSampleGradCubeArray(images[image], samplers[data.sampler], direction, 1, ddx(direction), ddy(direction));
   color += ImageGatherCubeArray(images[image], samplers[data.sampler], direction, 1, 2);
   color += ImageDrefGatherCubeArray(images[depth], samplers[data.sampler], direction, 1, data.f);
   color.x += ImageSampleDrefCubeArray(images[depth], samplers[data.sampler], direction, 1, data.f) + ImageSampleDrefLodCubeArray(images[depth], samplers[data.sampler], direction, 1, data.f, 0);
   color.xy = color.xy + ImageQueryLodCubeArray(images[image], samplers[data.sampler], direction);
   data.i = ImageSampleCubeArrays32(images[data.images[2]], samplers[data.sampler], direction, 1);
   data.size = ImageQuerySizeLodCubeArray(images[image], 0);
   data.size.x += ImageQueryLevelsCubeArray(images[image]);
   return color;
} @fragment

TestImageKindsInt :: (v: TestOut, p: TestPrim, data: *TestImageKindsData) -> f32x4 {
   using spirvIntrinsics;
   s := data.sampler;
   data.i  = ImageSample1Ds32(data.images[0], s, v.uv.x)                + ImageFetch1Ds32(data.images[0], 1, 0);
   data.i += ImageSample3Ds32(data.images[1], s, .{ v.uv.x, v.uv.y, 0 }) + ImageFetch3Ds32(data.images[1], .{ 1, 2, 3 }, 0);
   data.i += ImageSampleArrays32(data.images[2], s, v.uv, 1)            + ImageFetchArrays32(data.images[2], .{ 1, 2 }, 3, 0);
   data.i += ImageSampleCubes32(data.images[3], s, .{ v.uv.x, v.uv.y, 1 });
   return .{};
} @fragment

// the u32 functions, for _UINT images
TestImageKindsUint :: (v: TestOut, p: TestPrim, data: *TestImageKindsData) -> f32x4 {
   using spirvIntrinsics;
   s := data.sampler;
   u := v.uv.x;
   uvw := f32x3.{ v.uv.x, v.uv.y, 1 };
   data.u += ImageSampleu32(images[data.images[0]], samplers[s], v.uv) + ImageSampleu32(data.images[0], s, v.uv);
   data.u += ImageSample1Du32(images[data.images[1]], samplers[s], u) + ImageSample1Du32(data.images[1], s, u);
   data.u += ImageSample3Du32(images[data.images[2]], samplers[s], uvw) + ImageSample3Du32(data.images[2], s, uvw);
   data.u += ImageSampleCubeu32(images[data.images[3]], samplers[s], uvw) + ImageSampleCubeu32(data.images[3], s, uvw);
   data.u += ImageSampleArrayu32(images[data.images[4]], samplers[s], v.uv, 1) + ImageSampleArrayu32(data.images[4], s, v.uv, 1);
   data.u += ImageSampleCubeArrayu32(images[data.images[5]], samplers[s], uvw, 1) + ImageSampleCubeArrayu32(data.images[5], s, uvw, 1);
   data.u += ImageSampleOffsetu32(images[data.images[0]], samplers[s], v.uv, .{ 1, 2 }) + ImageSampleOffsetu32(data.images[0], s, v.uv, .{ 1, 2 });
   data.u += ImageSampleOffset1Du32(images[data.images[1]], samplers[s], u, 1) + ImageSampleOffset1Du32(data.images[1], s, u, 1);
   data.u += ImageSampleOffset3Du32(images[data.images[2]], samplers[s], uvw, .{ 1, 2, 3 }) + ImageSampleOffset3Du32(data.images[2], s, uvw, .{ 1, 2, 3 });
   data.u += ImageSampleOffsetArrayu32(images[data.images[4]], samplers[s], v.uv, 1, .{ 1, 2 }) + ImageSampleOffsetArrayu32(data.images[4], s, v.uv, 1, .{ 1, 2 });
   data.u += ImageFetchu32(images[data.images[0]], .{ 1, 2 }, 0) + ImageFetchu32(data.images[0], .{ 1, 2 }, 0);
   data.u += ImageFetch1Du32(images[data.images[1]], 1, 0) + ImageFetch1Du32(data.images[1], 1, 0);
   data.u += ImageFetch3Du32(images[data.images[2]], .{ 1, 2, 3 }, 0) + ImageFetch3Du32(data.images[2], .{ 1, 2, 3 }, 0);
   data.u += ImageFetchArrayu32(images[data.images[4]], .{ 1, 2 }, 3, 0) + ImageFetchArrayu32(data.images[4], .{ 1, 2 }, 3, 0);
   data.u += ImageFetchMSu32(images[data.images[6]], .{ 1, 2 }, 3) + ImageFetchMSu32(data.images[6], .{ 1, 2 }, 3);
   return .{};
} @fragment

// a gather of integers. it doesnt need derivatives, so it is in every stage
TestImageGatherInt :: (data: *TestImageKindsData) {
   using spirvIntrinsics;
   s := data.sampler;
   uv := f32x2.{ cast(f32) globalinvocationid.x, cast(f32) globalinvocationid.y } / 64;
   uvw := f32x3.{ uv.x, uv.y, 1 };
   data.i += ImageGathers32(images[data.images[0]], samplers[s], uv, 0) + ImageGathers32(data.images[0], s, uv, 0);
   data.i += ImageGatherCubes32(images[data.images[1]], samplers[s], uvw, 1) + ImageGatherCubes32(data.images[1], s, uvw, 1);
   data.i += ImageGatherArrays32(images[data.images[2]], samplers[s], uv, 1, 2) + ImageGatherArrays32(data.images[2], s, uv, 1, 2);
   data.i += ImageGatherCubeArrays32(images[data.images[3]], samplers[s], uvw, 1, 3) + ImageGatherCubeArrays32(data.images[3], s, uvw, 1, 3);
   data.i += ImageGatherOffsets32(images[data.images[0]], samplers[s], uv, 1, .{ 2, 3 }) + ImageGatherOffsets32(data.images[0], s, uv, 1, .{ 2, 3 });
   data.i += ImageGatherOffsetArrays32(images[data.images[2]], samplers[s], uv, 1, 1, .{ 2, 3 }) + ImageGatherOffsetArrays32(data.images[2], s, uv, 1, 1, .{ 2, 3 });
   data.u += ImageGatheru32(images[data.images[4]], samplers[s], uv, 0) + ImageGatheru32(data.images[4], s, uv, 0);
   data.u += ImageGatherCubeu32(images[data.images[5]], samplers[s], uvw, 1) + ImageGatherCubeu32(data.images[5], s, uvw, 1);
   data.u += ImageGatherArrayu32(images[data.images[6]], samplers[s], uv, 1, 2) + ImageGatherArrayu32(data.images[6], s, uv, 1, 2);
   data.u += ImageGatherCubeArrayu32(images[data.images[7]], samplers[s], uvw, 1, 3) + ImageGatherCubeArrayu32(data.images[7], s, uvw, 1, 3);
   data.u += ImageGatherOffsetu32(images[data.images[4]], samplers[s], uv, 1, .{ 2, 3 }) + ImageGatherOffsetu32(data.images[4], s, uv, 1, .{ 2, 3 });
   data.u += ImageGatherOffsetArrayu32(images[data.images[6]], samplers[s], uv, 1, 1, .{ 2, 3 }) + ImageGatherOffsetArrayu32(data.images[6], s, uv, 1, 1, .{ 2, 3 });
} @compute @8_8

// ImageSampleLod of integers. the lod is given, so it is in every stage too
TestImageSampleLodInt :: (data: *TestImageKindsData) {
   using spirvIntrinsics;
   s := data.sampler;
   uv := f32x2.{ cast(f32) globalinvocationid.x, cast(f32) globalinvocationid.y } / 64;
   uvw := f32x3.{ uv.x, uv.y, 1 };
   data.i += ImageSampleLods32(images[data.images[0]], samplers[s], uv, data.f) + ImageSampleLods32(data.images[0], s, uv, 0);
   data.i += ImageSampleLodOffsets32(images[data.images[0]], samplers[s], uv, data.f, .{ 1, 2 }) + ImageSampleLodOffsets32(data.images[0], s, uv, 0, .{ 1, 2 });
   data.i += ImageSampleLod1Ds32(images[data.images[1]], samplers[s], uv.x, data.f) + ImageSampleLod1Ds32(data.images[1], s, uv.x, 0);
   data.i += ImageSampleLodOffset1Ds32(images[data.images[1]], samplers[s], uv.x, data.f, 1) + ImageSampleLodOffset1Ds32(data.images[1], s, uv.x, 0, 1);
   data.i += ImageSampleLod3Ds32(images[data.images[2]], samplers[s], uvw, data.f) + ImageSampleLod3Ds32(data.images[2], s, uvw, 0);
   data.i += ImageSampleLodOffset3Ds32(images[data.images[2]], samplers[s], uvw, data.f, .{ 1, 2, 3 }) + ImageSampleLodOffset3Ds32(data.images[2], s, uvw, 0, .{ 1, 2, 3 });
   data.i += ImageSampleLodCubes32(images[data.images[3]], samplers[s], uvw, data.f) + ImageSampleLodCubes32(data.images[3], s, uvw, 0);
   data.i += ImageSampleLodArrays32(images[data.images[4]], samplers[s], uv, 1, data.f) + ImageSampleLodArrays32(data.images[4], s, uv, 1, 0);
   data.i += ImageSampleLodOffsetArrays32(images[data.images[4]], samplers[s], uv, 1, data.f, .{ 1, 2 }) + ImageSampleLodOffsetArrays32(data.images[4], s, uv, 1, 0, .{ 1, 2 });
   data.i += ImageSampleLodCubeArrays32(images[data.images[5]], samplers[s], uvw, 1, data.f) + ImageSampleLodCubeArrays32(data.images[5], s, uvw, 1, 0);
   data.u += ImageSampleLodu32(images[data.images[6]], samplers[s], uv, data.f) + ImageSampleLodu32(data.images[6], s, uv, 0);
   data.u += ImageSampleLodOffsetu32(images[data.images[6]], samplers[s], uv, data.f, .{ 1, 2 }) + ImageSampleLodOffsetu32(data.images[6], s, uv, 0, .{ 1, 2 });
   data.u += ImageSampleLod1Du32(images[data.images[7]], samplers[s], uv.x, data.f) + ImageSampleLod1Du32(data.images[7], s, uv.x, 0);
   data.u += ImageSampleLodOffset1Du32(images[data.images[7]], samplers[s], uv.x, data.f, 1) + ImageSampleLodOffset1Du32(data.images[7], s, uv.x, 0, 1);
   data.u += ImageSampleLod3Du32(images[data.images[8]], samplers[s], uvw, data.f) + ImageSampleLod3Du32(data.images[8], s, uvw, 0);
   data.u += ImageSampleLodOffset3Du32(images[data.images[8]], samplers[s], uvw, data.f, .{ 1, 2, 3 }) + ImageSampleLodOffset3Du32(data.images[8], s, uvw, 0, .{ 1, 2, 3 });
   data.u += ImageSampleLodCubeu32(images[data.images[9]], samplers[s], uvw, data.f) + ImageSampleLodCubeu32(data.images[9], s, uvw, 0);
   data.u += ImageSampleLodArrayu32(images[data.images[10]], samplers[s], uv, 1, data.f) + ImageSampleLodArrayu32(data.images[10], s, uv, 1, 0);
   data.u += ImageSampleLodOffsetArrayu32(images[data.images[10]], samplers[s], uv, 1, data.f, .{ 1, 2 }) + ImageSampleLodOffsetArrayu32(data.images[10], s, uv, 1, 0, .{ 1, 2 });
   data.u += ImageSampleLodCubeArrayu32(images[data.images[11]], samplers[s], uvw, 1, data.f) + ImageSampleLodCubeArrayu32(data.images[11], s, uvw, 1, 0);
} @compute @8_8

// the integers and the f64 of the inputs of a fragment shader are Flat, the f32 ones are interpolated. see WriteFlatDecorations
TestFlatInner :: struct { weight: f32; index: u32; }
TestFlatVertex :: struct {
   uv:      f32x2;
   id:      u32;
   cell:    s32x3;
   d:       f64;
   normal:  f32x3;
   indices: [2] u32;
   inner:   TestFlatInner;
   inners:  [2] TestFlatInner;
   basis:   mat3;
}
TestFlatPrimitive :: struct { color: f32x4; material: u32; inner: TestFlatInner; }

TestFlatInputs :: (v: TestFlatVertex, p: TestFlatPrimitive, data: *TestImageKindsData) -> f32x4 {
   copy := v; // the struct of a local variable can be the one of the input
   copy.id += p.material + p.inner.index;
   data.u.x = copy.id + v.indices[1] + v.inner.index + v.inners[data.i.x].index;
   data.i.x = v.cell.z;
   data.f = v.d.(f32) + v.inner.weight + v.basis[1].y;
   return p.color * v.uv.x + v.normal.x;
} @fragment

// none of the inputs are used, and both are the same struct (a member cant be decorated twice)
TestFlatUnusedInputs :: (v: TestFlatPrimitive, p: TestFlatPrimitive, data: *TestImageKindsData) -> f32x4 {
   return .{ 1, 1, 1, 1 };
} @fragment

// f64 and 16 bit members need capabilities, also if the shader never uses the input or the output
TestWideVertex :: struct { uv: f32x2; d: f64; }
TestWidePrimitive :: struct { inner: TestWideInner; }
TestWideInner :: struct { small: s16x2; }

TestUnusedWideInputs :: (v: TestWideVertex, p: TestWidePrimitive, data: *TestImageKindsData) -> f32x4 {
   return .{ 1, 1, 1, 1 };
} @fragment

TestUnusedWideOutputs :: (v: [] TestWideVertex, p: [] TestWidePrimitive, data: *TestImageKindsData) {
   spirvIntrinsics.SetMeshOutputs(0, 0);
} @mesh @1 @3_1 @triangles

TestStorageImage1D :: (data: *TestImageKindsData) {
   using spirvIntrinsics;
   floats, integers, unsigned := data.images[0], data.images[1], data.images[2];
   ImageWrite(images[floats],   data.i.x, ImageRead(images[floats], data.i.x) + 1);
   ImageWrite(images[integers], data.i.x, ImageReads32(images[integers], data.i.x) + 1);
   ImageWrite(unsigned,         data.i.x, ImageReadu32(unsigned, data.i.x) + 1);
   data.size.x = ImageQuerySize1D(images[floats]);

   {
      index := data.images[3];
      x: s32 = data.i.w;
      x += ImageAtomicAdd(images[index], data.i.x, x);
      x += ImageAtomicMin(images[index], data.i.x, x);
      x += ImageAtomicMax(images[index], data.i.x, x);
      x += ImageAtomicAnd(images[index], data.i.x, x);
      x += ImageAtomicOr(images[index], data.i.x, x);
      x += ImageAtomicXor(images[index], data.i.x, x);
      x += ImageAtomicExchange(images[index], data.i.x, x);
      x += ImageAtomicCompareExchange(index, data.i.x, x, x + 1);
      ImageAtomicStore(images[index], data.i.x, x, .Release);
      x += ImageAtomicLoads32(index, data.i.x, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[4];
      x: u32 = data.u.w;
      x += ImageAtomicAdd(images[index], data.i.x, x);
      x += ImageAtomicMin(images[index], data.i.x, x);
      x += ImageAtomicMax(images[index], data.i.x, x);
      x += ImageAtomicAnd(images[index], data.i.x, x);
      x += ImageAtomicOr(images[index], data.i.x, x);
      x += ImageAtomicXor(images[index], data.i.x, x);
      x += ImageAtomicExchange(images[index], data.i.x, x);
      x += ImageAtomicCompareExchange(index, data.i.x, x, x + 1);
      ImageAtomicStore(images[index], data.i.x, x, .Release);
      x += ImageAtomicLoadu32(index, data.i.x, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[5];
      x: s64 = cast(s64) data.i.w;
      x += ImageAtomicAdd(images[index], data.i.x, x);
      x += ImageAtomicMin(images[index], data.i.x, x);
      x += ImageAtomicMax(images[index], data.i.x, x);
      x += ImageAtomicAnd(images[index], data.i.x, x);
      x += ImageAtomicOr(images[index], data.i.x, x);
      x += ImageAtomicXor(images[index], data.i.x, x);
      x += ImageAtomicExchange(images[index], data.i.x, x);
      x += ImageAtomicCompareExchange(index, data.i.x, x, x + 1);
      ImageAtomicStore(images[index], data.i.x, x, .Release);
      x += ImageAtomicLoads64(index, data.i.x, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[6];
      x: u64 = cast(u64) data.u.w;
      x += ImageAtomicAdd(images[index], data.i.x, x);
      x += ImageAtomicMin(images[index], data.i.x, x);
      x += ImageAtomicMax(images[index], data.i.x, x);
      x += ImageAtomicAnd(images[index], data.i.x, x);
      x += ImageAtomicOr(images[index], data.i.x, x);
      x += ImageAtomicXor(images[index], data.i.x, x);
      x += ImageAtomicExchange(images[index], data.i.x, x);
      x += ImageAtomicCompareExchange(index, data.i.x, x, x + 1);
      ImageAtomicStore(images[index], data.i.x, x, .Release);
      x += ImageAtomicLoadu64(index, data.i.x, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[7];
      x := data.f;
      x += ImageAtomicAdd(images[index], data.i.x, x);
      x += ImageAtomicMin(images[index], data.i.x, x);
      x += ImageAtomicMax(images[index], data.i.x, x);
      x += ImageAtomicExchange(images[index], data.i.x, x);
      ImageAtomicStore(index, data.i.x, x);
      data.f = x + ImageAtomicLoad(images[index], data.i.x);
   }
} @compute @1

TestStorageImage3D :: (data: *TestImageKindsData) {
   using spirvIntrinsics;
   floats, integers, unsigned := data.images[0], data.images[1], data.images[2];
   ImageWrite(images[floats],   data.i.xyz, ImageRead(images[floats], data.i.xyz) + 1);
   ImageWrite(images[integers], data.i.xyz, ImageReads32(images[integers], data.i.xyz) + 1);
   ImageWrite(unsigned,         data.i.xyz, ImageReadu32(unsigned, data.i.xyz) + 1);
   data.size = ImageQuerySize3D(images[floats]);

   {
      index := data.images[3];
      x: s32 = data.i.w;
      x += ImageAtomicAdd(images[index], data.i.xyz, x);
      x += ImageAtomicMin(images[index], data.i.xyz, x);
      x += ImageAtomicMax(images[index], data.i.xyz, x);
      x += ImageAtomicAnd(images[index], data.i.xyz, x);
      x += ImageAtomicOr(images[index], data.i.xyz, x);
      x += ImageAtomicXor(images[index], data.i.xyz, x);
      x += ImageAtomicExchange(images[index], data.i.xyz, x);
      x += ImageAtomicCompareExchange(index, data.i.xyz, x, x + 1);
      ImageAtomicStore(images[index], data.i.xyz, x, .Release);
      x += ImageAtomicLoads32(index, data.i.xyz, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[4];
      x: u32 = data.u.w;
      x += ImageAtomicAdd(images[index], data.i.xyz, x);
      x += ImageAtomicMin(images[index], data.i.xyz, x);
      x += ImageAtomicMax(images[index], data.i.xyz, x);
      x += ImageAtomicAnd(images[index], data.i.xyz, x);
      x += ImageAtomicOr(images[index], data.i.xyz, x);
      x += ImageAtomicXor(images[index], data.i.xyz, x);
      x += ImageAtomicExchange(images[index], data.i.xyz, x);
      x += ImageAtomicCompareExchange(index, data.i.xyz, x, x + 1);
      ImageAtomicStore(images[index], data.i.xyz, x, .Release);
      x += ImageAtomicLoadu32(index, data.i.xyz, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[5];
      x: s64 = cast(s64) data.i.w;
      x += ImageAtomicAdd(images[index], data.i.xyz, x);
      x += ImageAtomicMin(images[index], data.i.xyz, x);
      x += ImageAtomicMax(images[index], data.i.xyz, x);
      x += ImageAtomicAnd(images[index], data.i.xyz, x);
      x += ImageAtomicOr(images[index], data.i.xyz, x);
      x += ImageAtomicXor(images[index], data.i.xyz, x);
      x += ImageAtomicExchange(images[index], data.i.xyz, x);
      x += ImageAtomicCompareExchange(index, data.i.xyz, x, x + 1);
      ImageAtomicStore(images[index], data.i.xyz, x, .Release);
      x += ImageAtomicLoads64(index, data.i.xyz, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[6];
      x: u64 = cast(u64) data.u.w;
      x += ImageAtomicAdd(images[index], data.i.xyz, x);
      x += ImageAtomicMin(images[index], data.i.xyz, x);
      x += ImageAtomicMax(images[index], data.i.xyz, x);
      x += ImageAtomicAnd(images[index], data.i.xyz, x);
      x += ImageAtomicOr(images[index], data.i.xyz, x);
      x += ImageAtomicXor(images[index], data.i.xyz, x);
      x += ImageAtomicExchange(images[index], data.i.xyz, x);
      x += ImageAtomicCompareExchange(index, data.i.xyz, x, x + 1);
      ImageAtomicStore(images[index], data.i.xyz, x, .Release);
      x += ImageAtomicLoadu64(index, data.i.xyz, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[7];
      x := data.f;
      x += ImageAtomicAdd(images[index], data.i.xyz, x);
      x += ImageAtomicMin(images[index], data.i.xyz, x);
      x += ImageAtomicMax(images[index], data.i.xyz, x);
      x += ImageAtomicExchange(images[index], data.i.xyz, x);
      ImageAtomicStore(index, data.i.xyz, x);
      data.f = x + ImageAtomicLoad(images[index], data.i.xyz);
   }
} @compute @1

TestStorageImageArray :: (data: *TestImageKindsData) {
   using spirvIntrinsics;
   floats, integers, unsigned := data.images[0], data.images[1], data.images[2];
   ImageWriteArray(images[floats],   data.i.xy, data.i.z, ImageReadArray(images[floats], data.i.xy, data.i.z) + 1);
   ImageWriteArray(images[integers], data.i.xy, data.i.z, ImageReadArrays32(images[integers], data.i.xy, data.i.z) + 1);
   ImageWriteArray(unsigned,         data.i.xy, data.i.z, ImageReadArrayu32(unsigned, data.i.xy, data.i.z) + 1);
   data.size = ImageQuerySizeArray(images[floats]);

   {
      index := data.images[3];
      x: s32 = data.i.w;
      x += ImageAtomicAddArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMinArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMaxArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicAndArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicOrArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicXorArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicExchangeArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicCompareExchangeArray(index, data.i.xy, data.i.z, x, x + 1);
      ImageAtomicStoreArray(images[index], data.i.xy, data.i.z, x, .Release);
      x += ImageAtomicLoadArrays32(index, data.i.xy, data.i.z, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[4];
      x: u32 = data.u.w;
      x += ImageAtomicAddArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMinArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMaxArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicAndArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicOrArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicXorArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicExchangeArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicCompareExchangeArray(index, data.i.xy, data.i.z, x, x + 1);
      ImageAtomicStoreArray(images[index], data.i.xy, data.i.z, x, .Release);
      x += ImageAtomicLoadArrayu32(index, data.i.xy, data.i.z, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[5];
      x: s64 = cast(s64) data.i.w;
      x += ImageAtomicAddArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMinArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMaxArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicAndArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicOrArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicXorArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicExchangeArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicCompareExchangeArray(index, data.i.xy, data.i.z, x, x + 1);
      ImageAtomicStoreArray(images[index], data.i.xy, data.i.z, x, .Release);
      x += ImageAtomicLoadArrays64(index, data.i.xy, data.i.z, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[6];
      x: u64 = cast(u64) data.u.w;
      x += ImageAtomicAddArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMinArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMaxArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicAndArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicOrArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicXorArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicExchangeArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicCompareExchangeArray(index, data.i.xy, data.i.z, x, x + 1);
      ImageAtomicStoreArray(images[index], data.i.xy, data.i.z, x, .Release);
      x += ImageAtomicLoadArrayu64(index, data.i.xy, data.i.z, .Acquire);
      data.f += cast(f32) x;
   }
   {
      index := data.images[7];
      x := data.f;
      x += ImageAtomicAddArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMinArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicMaxArray(images[index], data.i.xy, data.i.z, x);
      x += ImageAtomicExchangeArray(images[index], data.i.xy, data.i.z, x);
      ImageAtomicStoreArray(index, data.i.xy, data.i.z, x);
      data.f = x + ImageAtomicLoadArray(images[index], data.i.xy, data.i.z);
   }
} @compute @1

TestStorageImageReadWrite :: (data: *TestTextureData) {
   using spirvIntrinsics;
   c := ImageSampleGrad(images[data.image], samplers[data.sampler], .{ 0, 0 }, .{ 0, 0 }, .{ 1, 1 });
   coordinate := s32x2.{ xx globalinvocationid.x, xx globalinvocationid.y };
   ImageWrite(images[data.storage], coordinate, ImageRead(images[data.storage], coordinate) + c);
} @compute @8_8

TestSmallAndDoubleData :: struct {
   a: s8;
   b: s16;
   c: u16;
   d: f64;
   v: s16x3;
   w: u16x2;
   x: f64x4;
   y: s8x4;
   f: f32;
   i: s32;
}

// s8, s16, u16 and f64 and their vectors. Int16 and Float64 are only declared if they are used
TestSmallIntegersAndDoubles :: (data: *TestSmallAndDoubleData) {
   using spirvIntrinsics;
   a: s8 = -3;
   b: s16 = -300;
   c: u16 = 60000;
   d: f64 = 1.5;

   data.a = a + data.a;
   data.b = b * data.b;
   data.c = c + 1;
   data.d = d * data.d + 2;
   data.v = data.v + s16x3.{ 1, -2, 3 };
   data.w = data.w * 2;
   data.x = data.x + f64x4.{ 1, 2, 3, 4 };
   data.y = -data.y;

   data.f = cast(f32) data.d;
   data.d = cast(f64) data.f;
   data.i = cast(s32) data.b + cast(s32) data.a + cast(s32) data.c;
   data.b = cast,trunc(s16) data.i;
   if data.x.y > 2  data.d = 0;
} @compute @1

TestLoopSemanticsData :: struct {
   view:  [] s32;
   other: *s32;
   out:   *s32;
   n:     s32;
}

TestGetLoopView :: (data: *TestLoopSemanticsData) -> [] s32 { return data.view; }

// the loops behave like the cpu backend of jai
TestForSemantics :: (o: [] TestOut, p: [] TestPrim, data: *TestLoopSemanticsData) {
   using spirvIntrinsics;
   // it of a for * loop is computed at the start of the iteration. changing it_index or the array doesnt change it
   for * data.view {
      before := it.*;
      it_index += 1;
      data.view.data = data.other;
      data.out[0] = before + it.*;
   }

   // a call is evaluated once, its value is iterated
   for * TestGetLoopView(data)  it.* += 1;
   for TestGetLoopView(data)    data.n += it;

   // the array is referenced: the count of the view is read in every iteration
   for data.view {
      if it_index == 0  data.view.count = 2;
      data.n += it;
   }

   // a local array view
   view := data.view;
   view[0] = 3;

   // the end of a range is read in every iteration if it is a local variable, otherwise it is evaluated once
   n: s32 = 3;
   for 0..n       { if it == 0 n = 1; data.n += it; }
   for 0..data.n  { if it == 0 data.n = 1; }
   lo: s32 = 0;
   for < lo..n    { if it == 3 lo = 2; }
} @mesh @1_1_1 @1_1 @triangles

TestHandle :: #type,isa u32;

TestHashData :: struct {
   handle: TestHandle;
   u:      u32;
   f:      f32;
}

// constants are compared by their bits (0.0 and -0.0 are different constants, NaN is equal to itself), a variant that is not distinct is its type
TestConstantBitsAndVariants :: (data: *TestHashData) {
   using spirvIntrinsics;
   h: TestHandle = data.handle;
   data.u = h + data.u;

   TEST_NAN :: 0h7FC0_0000;
   zero := -0.0;
   n: f32 = TEST_NAN;
   data.f = zero + 0.0 + n + TEST_NAN;
} @compute @1

TestByValueStruct :: struct {
   color: f32x3;
   inner: TestInner;
   table: [4] f32;
}

TestByValueLuminance :: (c: f32x3) -> f32 {
   using spirvIntrinsics;
   return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z;
}

TestByValueMembers :: (s: TestByValueStruct, i: s32) -> f32 {
   using spirvIntrinsics;
   sum := s.color.y + s.inner.value + xx s.inner.indices.z + s.table[2] + s.table[i];
   for s.table  sum += it;
   return sum;
}

TestByValueArray :: (a: [4] f32, i: s32) -> f32 {
   using spirvIntrinsics;
   sum := a[1] + a[i];
   for a  sum += it;
   return sum;
}

TestByValueReturnArray :: (f: f32) -> [4] f32 {
   using spirvIntrinsics;
   result: [4] f32;
   result[0] = f;
   return result;
}

TestMacroRandom :: (state: *u32) -> f32 #expand {
   using spirvIntrinsics;
   state.* = state.* * 747796405 + 2891336453;
   return cast(f32) (state.* >> 8) * 5.9604645e-8;
}

TestMacroRandomTwice :: (state: *u32) -> f32 #expand {
   using spirvIntrinsics;
   return TestMacroRandom(state) + TestMacroRandom(state);
}

TestMacroSetInner :: (inner: *TestInner, value: f32) #expand {
   using spirvIntrinsics;
   inner.value = value;
   inner.indices.y += 1;
}

// the address of a local variable can be the argument of a pointer parameter of a macro, the macro uses the pointer directly
TestMacroLocalPointer :: (data: *TestData) {
   using spirvIntrinsics;
   rng: u32 = data.u;
   data.f = TestMacroRandom(*rng) + TestMacroRandomTwice(*rng);

   inners: [2] TestInner;
   TestMacroSetInner(*inners[data.i], data.f);
   local: TestInner;
   TestMacroSetInner(*local, 2);
   TestMacroIncrement(*local.indices.x, 3);
   data.inner.* = local;
   data.u = rng + xx inners[1].indices.y;
} @compute @1

// the members and elements of parameters that are passed by value (vectors, structs, arrays) can be read
TestByValueParameters :: (data: *TestData) {
   using spirvIntrinsics;
   s: TestByValueStruct;
   s.color = data.v3;
   s.inner = data.inner.*;
   s.table[2] = data.f;
   data.f = TestByValueLuminance(data.v3) + TestByValueMembers(s, data.i) + TestByValueArray(s.table, data.i) + TestByValueReturnArray(data.f)[data.i];
} @compute @1

TestByValuePointerMembers :: (d: TestData, i: s32) -> f32 {
   using spirvIntrinsics;
   d.floats[i] = 1;
   d.inner[i].indices.y = 2;
   return d.floats[i * 3] + d.floats.* + xx d.ints[1] + d.inner.value + d.inner[1].value + xx d.inner[i].indices.z;
}

TestReturnPointer :: (data: *TestData) -> *f32 {
   using spirvIntrinsics;
   return data.floats;
}

TestReturnInner :: (data: *TestData) -> *TestInner {
   using spirvIntrinsics;
   return data.inner;
}

// the pointer members of a struct parameter that is passed by value, and returned pointers, can be indexed and dereferenced
TestByValuePointerParameter :: (data: *TestData) {
   using spirvIntrinsics;
   data.f = TestByValuePointerMembers(data.*, data.i) + TestReturnPointer(data)[data.i] + TestReturnInner(data).value + TestReturnInner(data)[1].value;
   TestReturnPointer(data)[2] = data.f;
   TestReturnInner(data).indices.x = 3;
} @compute @1

//
TestTaskData :: struct {
   values:  *u32;
   count:   u32;
}

TestTaskPayload :: struct {
   ids:     [4] u32;
   color:   f32x4;
   model:   mat4;
   count:   u32;
   small:   u8;
   medium:  u16;
   visible: bool;
   values:  *u32;
}

testGlobalTaskPayload: TestTaskPayload; @taskpayload

TestTaskNoPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1);
} @task @1

// the draw of a multi draw. the mesh shader after a task shader cant read drawindex, it gets it in the payload
TestTaskDrawIndex :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   payload.count = cast(u32) drawindex;
   EmitMeshTasks(data.values[drawindex], 1, 1, *payload);
} @task @1

// without a task shader
TestMeshDrawIndex :: (v: [] TestOut, p: [] TestPrim, data: *TestTaskData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   for 0..2  meshvertices[it].position = .{ cast(f32) data.values[drawindex], cast(f32) it, 0, 1 };
   meshtriangles[0] = .{ 0, 1, 2 };
} @mesh @1 @3_1 @triangles

TestTaskLiteralsAndRuntimeCounts :: (data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(data.count, data.values[0] + 1, 1);
} @task @32_2_1

TestTaskNamedArguments :: (data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(groupCountZ = 1, groupCountX = data.count, groupCountY = 2);
} @task @32

TestTaskLocalPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   payload.ids[localinvocationid.x] = data.values[localinvocationid.x];
   payload.count = data.count;
   payload.small = 3;
   payload.medium = 4;
   payload.visible = data.count > 0;
   payload.color = .{ 1, 2, 3, 4 };
   payload.values = data.values;
   WorkgroupBarrier();
   EmitMeshTasks(payload.count, 1, 1, *payload);
} @task @4

TestTaskGlobalPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   testGlobalTaskPayload.count = 7;
   EmitMeshTasks(1, 1, 1, *testGlobalTaskPayload);
} @task @1_1_1

TestTaskPayloadNamedArgument :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   EmitMeshTasks(payload = *payload, groupCountX = 1, groupCountY = 1, groupCountZ = 1);
} @task @1

TestTaskAtomicOnPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   slot := AtomicAdd(*payload.count, 1);
   payload.ids[slot] = localinvocationindex.(u32);
   WorkgroupBarrier();
   EmitMeshTasks(payload.count, 1, 1, *payload);
} @task @4

TestTaskBothBranches :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   if (data.count > 3) {
      EmitMeshTasks(3, 1, 1, *payload);
   } else {
      EmitMeshTasks(data.count, 1, 1, *payload);
   }
} @task @1

TestTaskCodeAfterEmit :: (data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1);
   data.count = 2;
   return;
} @task @1

TestTaskFillPayloadMacro :: (payload: *TestTaskPayload, count: u32) #expand {
   using spirvIntrinsics;
   payload.count = count;
}

TestTaskPayloadThroughMacro :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   TestTaskFillPayloadMacro(*payload, 5);
   EmitMeshTasks(1, 1, 1, *payload);
} @task @1

TestTaskEmitMacro :: (payload: *TestTaskPayload) #expand {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1, payload);
}

TestTaskEmitThroughMacro :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   TestTaskEmitMacro(*payload);
} @task @1

TestTaskFinish :: () {
   using spirvIntrinsics;
   testGlobalTaskPayload.count += 1;
   EmitMeshTasks(1, 1, 1, *testGlobalTaskPayload);
}

TestTaskEmitInProcedure :: (data: *TestTaskData) {
   using spirvIntrinsics;
   TestTaskFinish();
} @task @1

TestTaskBuiltins :: (data: *TestTaskData) {
   using spirvIntrinsics;
   id := workgroupid.x + numworkgroups.y + globalinvocationid.z + localinvocationid.x;
   sharedValue: u32; @workgroup
   sharedValue = id;
   EmitMeshTasks(sharedValue, 1, 1);
} @task @2

TestTaskMeshOut :: struct {
   value: f32;
}

TestTaskMeshPrimitive :: struct { }

TestMeshLocalTaskPayload :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   SetMeshOutputs(payload.count, 1);
   meshvertices[0].position = payload.color;
   o[0].value = cast(f32) payload.ids[workgroupid.x];
   meshtriangles[0] = .{ 0, 0, 0 };
} @mesh @1 @3_1 @triangles

TestMeshGlobalTaskPayload :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   SetMeshOutputs(testGlobalTaskPayload.count, 1);
   count := testGlobalTaskPayload.values[0];
   meshvertices[0].position = testGlobalTaskPayload.model * f32x4.{ 0, 0, 0, cast(f32) count };
} @mesh @1 @3_1 @triangles

// a mesh shader cant write the task payload but it can read it with an atomic load
TestMeshAtomicLoadTaskPayload :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   count := AtomicLoad(*payload.count);
   SetMeshOutputs(count, 1);
   o[0].value = cast(f32) count;
   meshtriangles[0] = .{ 0, 0, 0 };
} @mesh @1 @3_1 @triangles

TestWorkgroupStructWithUnusedSmallInteger :: struct {
   used:    u32;
   unused:  u16;
}

// the capability of the type of a workgroup variable is needed even if the member is never used
TestWorkgroupUnusedSmallInteger :: (data: *TestComputeData) {
   using spirvIntrinsics;
   value: TestWorkgroupStructWithUnusedSmallInteger; @workgroup
   value.used = 1;
} @compute @1

TestRayPayloadWithUnusedSmallInteger :: struct {
   used:    u32;
   unused:  u16;
}

// the capability of the type of a ray payload is needed even if the member is never used
TestRgenUnusedSmallInteger :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayloadWithUnusedSmallInteger; @payload
   payload.used = 1;
   TraceRay(data.tlas, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
} @rgen

TestRmissUnusedSmallInteger :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayloadWithUnusedSmallInteger; @payloadin
   payload.used = 1;
} @rmiss

// a defer that has run when the invocation ends is fine
TestTaskDeferScopeEnded :: (data: *TestTaskData) {
   using spirvIntrinsics;
   {
      defer data.count = 1;
      data.values[0] = 2;
   }
   for 0..3 {
      defer data.count += 1;
      if (it == 2) continue;
      data.values[it] = 3;
   }
   EmitMeshTasks(data.count, 1, 1);
} @task @1

TestTaskDeferHelper :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count += 1;
   data.values[0] = 1;
}

TestTaskDeferInProcedureThatReturned :: (data: *TestTaskData) {
   using spirvIntrinsics;
   TestTaskDeferHelper(data);
   EmitMeshTasks(data.count, 1, 1);
} @task @1

// the procedure cant end the invocation, so the defer is still going to run
TestTaskDeferWithCallThatCantEnd :: (data: *TestTaskData) {
   using spirvIntrinsics;
   {
      defer data.count = 1;
      TestTaskDeferHelper(data);
   }
   EmitMeshTasks(1, 1, 1);
} @task @1

TestTaskBacktickedDeferHelper :: (data: *TestTaskData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   defer,scope(caller) data.count = 1;
}

TestTaskBacktickedDeferScopeEnded :: (data: *TestTaskData) {
   using spirvIntrinsics;
   {
      TestTaskBacktickedDeferHelper(data);
   }
   EmitMeshTasks(1, 1, 1);
} @task @1

// the defers run in reverse, nothing is pending when the deferred EmitMeshTasks runs. it runs on the return too.
TestTaskDeferredEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer EmitMeshTasks(data.count, 1, 1);
   defer data.values[0] = 1;
   if (data.count > 3) return;
   data.count = 2;
} @task @1

// the defer hasnt been reached on the path where the invocation ends
TestTaskDeferAfterEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   if (data.count > 3) EmitMeshTasks(3, 1, 1);
   defer EmitMeshTasks(1, 1, 1);
   data.count = 2;
} @task @1

TestRahitDeferScopeEnded :: (data: *TestRgenData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   {
      defer payload.hit = true;
      payload.color = .{ 1, 0, 0, 1 };
   }
   if raytmax > 100  TerminateRay();
   IgnoreIntersection();
} @rahit

//
// spirvIntrinsics.x is x. each TestIntrinsicsDot shader below doesnt have using spirvIntrinsics; and writes spirvIntrinsics. in front of every intrinsic,
// its TestIntrinsicsUsing twin is the same shader with using spirvIntrinsics;. both have to compile to the same spirv (only the names differ).
//
TestIntrinsicsDotLength :: (v: f32x3) -> f32 {
   return spirvIntrinsics.length(v) + spirvIntrinsics.dot(v, v);
}

TestIntrinsicsDotProceed :: (q: *RayQuery) -> bool {
   return spirvIntrinsics.RayQueryProceed(q);
}

TestIntrinsicsDotMesh :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   spirvIntrinsics.SetMeshOutputs(3, 1);
   index := spirvIntrinsics.localinvocationindex;
   spirvIntrinsics.meshvertices[index].position = .{ 0, cast(f32) spirvIntrinsics.workgroupid.x, 0, 1 };
   o[index].uv = .{ cast(f32) spirvIntrinsics.meshvertices.count, 0 };
   if (index == 0) {
      spirvIntrinsics.meshtriangles[0] = .{ 0, 1, 2 };
      spirvIntrinsics.meshprimitives[0].primitiveId = data.i;
   }
   data.f = TestIntrinsicsDotLength(data.v3) + spirvIntrinsics.clamp(data.f, 0, 1);
   old := spirvIntrinsics.AtomicAdd(*data.u, 1, MemorySemantics.AcquireRelease);
   data.v3 = spirvIntrinsics.vectorcast(f32x3, s32x3.{ xx old, 1, 2 });
} @mesh @3_1_1 @3_1 @triangles

TestIntrinsicsDotFragment :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   color := spirvIntrinsics.ImageSample(spirvIntrinsics.images[data.u], spirvIntrinsics.samplers[data.u + 1], v.uv);
   color += spirvIntrinsics.ImageSample(data.u, data.u + 2, v.uv);
   color.x += cast(f32) spirvIntrinsics.ImageQuerySizeLod(spirvIntrinsics.images[data.u], 0).x;
   spirvIntrinsics.fragdepth = spirvIntrinsics.fragcoord.z;
   if (!spirvIntrinsics.frontfacing) spirvIntrinsics.discard();
   return color;
} @fragment

TestIntrinsicsDotRayQuery :: (v: TestOut, p: TestPrim, data: *TestRgenData) -> f32x4 {
   q: RayQuery;
   flags := RayFlags.Opaque | .TerminateOnFirstHit;
   spirvIntrinsics.RayQueryInitialize(*q, data.tlas, flags, 0xFF, f32x3.{ v.uv.x, v.uv.y, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while TestIntrinsicsDotProceed(*q) {}
   shadow := ifx spirvIntrinsics.RayQueryGetCommittedType(*q) == RayQueryCommitted.Triangle then 0.2 else 1.0;
   return f32x4.{ shadow, shadow, shadow, 1 };
} @fragment
TestIntrinsicsUsingLength :: (v: f32x3) -> f32 {
   using spirvIntrinsics;
   return length(v) + dot(v, v);
}

TestIntrinsicsUsingProceed :: (q: *RayQuery) -> bool {
   using spirvIntrinsics;
   return RayQueryProceed(q);
}

TestIntrinsicsUsingMesh :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   index := localinvocationindex;
   meshvertices[index].position = .{ 0, cast(f32) workgroupid.x, 0, 1 };
   o[index].uv = .{ cast(f32) meshvertices.count, 0 };
   if (index == 0) {
      meshtriangles[0] = .{ 0, 1, 2 };
      meshprimitives[0].primitiveId = data.i;
   }
   data.f = TestIntrinsicsUsingLength(data.v3) + clamp(data.f, 0, 1);
   old := AtomicAdd(*data.u, 1, MemorySemantics.AcquireRelease);
   data.v3 = vectorcast(f32x3, s32x3.{ xx old, 1, 2 });
} @mesh @3_1_1 @3_1 @triangles

TestIntrinsicsUsingFragment :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   color := ImageSample(images[data.u], samplers[data.u + 1], v.uv);
   color += ImageSample(data.u, data.u + 2, v.uv);
   color.x += cast(f32) ImageQuerySizeLod(images[data.u], 0).x;
   fragdepth = fragcoord.z;
   if (!frontfacing) discard();
   return color;
} @fragment

TestIntrinsicsUsingRayQuery :: (v: TestOut, p: TestPrim, data: *TestRgenData) -> f32x4 {
   using spirvIntrinsics;
   q: RayQuery;
   flags := RayFlags.Opaque | .TerminateOnFirstHit;
   RayQueryInitialize(*q, data.tlas, flags, 0xFF, f32x3.{ v.uv.x, v.uv.y, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while TestIntrinsicsUsingProceed(*q) {}
   shadow := ifx RayQueryGetCommittedType(*q) == RayQueryCommitted.Triangle then 0.2 else 1.0;
   return f32x4.{ shadow, shadow, shadow, 1 };
} @fragment


//
// unions (see UnionLayout in compiler.jai)
//

TestUnionKind :: enum u32 { Circle; Box; Color; Matrix; Nested; Nothing; }

TestUnionNested :: struct {
   a: f32x3;
   b: u32;
   c: [3] s32;
}

TestUnionShape :: union kind: TestUnionKind {
   .Circle ,, radius: f32 = 1.5;
   .Box    ,, half:   f32x2;
   .Color  ,, bits:   u32;
   .Matrix ,, matrix: mat3;
   .Nested ,, nested: TestUnionNested;
}

// the storage is made of u8, the bigger scalars are put together from them
TestUnionSmallKind :: enum u8 { A; B; C; D; E; F; G; H; }
TestUnionSmall :: union kind: TestUnionSmallKind = .C {
   .A ,, a: u8;
   .B ,, b: [3] u16;
   .C ,, c: u32 = 0x1234_5678;
   .D ,, d: f64;
   .E ,, e: bool;
   .F ,, f: s8x3;
   .G ,, g: u64;
   .H ,, h: bool2;
}

TestUnionPointerKind :: enum u16 { Pointer; View; Address; }
TestUnionPointer :: union kind: TestUnionPointerKind {
   .Pointer ,, pointer: *u32;
   .View    ,, view:    [] u32;
   .Address ,, address: u64;
}

// the tag is s64. a union in a union, and a member reached through using
TestUnionOuterKind :: enum { Shape; Pair; Many; }
TestUnionPair :: struct { using shape: TestUnionShape; weight: f32 = 0.25; }
TestUnionOuter :: union kind: TestUnionOuterKind = .Pair {
   .Shape ,, shape: TestUnionShape;
   .Pair  ,, pair:  TestUnionPair;
   .Many  ,, many:  [2] TestUnionSmall;
}

// anonymous unions all have the same (empty) name
TestUnionAnonymous :: struct {
   before: u32 = 7;
   using first: union kind: TestUnionKind { .Circle ,, r: f32; .Color ,, c: u32; };
   using second: union tag: TestUnionKind { .Circle ,, x: u32; .Color ,, y: f32; };
   union { f: f32; u: u32; bytes: u8x4; }
   after: u32 = 9;
}

TestUnionData :: struct {
   index:     s32;
   one:       f32;
   shape:     TestUnionShape;
   shapes:    [4] TestUnionShape;
   small:     TestUnionSmall;
   pointer:   TestUnionPointer;
   outer:     TestUnionOuter;
   anonymous: TestUnionAnonymous;
   values:    *u32;
   out:       *u32;
}

// in a buffer the members are pointers
TestUnionBuffer :: (data: *TestUnionData) {
   using spirvIntrinsics;
   out := data.out;
   for * data.shapes {
      if #complete it.kind == {
         case .Circle;  out[it_index] = asuint(it.radius);
         case .Box;     out[it_index] = asuint(it.half.x + it.half.y);
         case .Color;   out[it_index] = it.bits;
         case .Matrix;  out[it_index] = asuint(it.matrix[data.index].z);
         case .Nested;  out[it_index] = xx it.nested.c[data.index];
         case .Nothing; out[it_index] = 1000;
      }
   }

   data.shape.kind = .Nested;
   data.shape.nested = .{ a = .{ 1, 2, 3 }, b = 4, c = .[5, 6, 7] };
   data.shape.nested.c[data.index] += 10;
   data.shape.nested.a.y *= 2;
   out[4] = asuint(data.shape.radius);
   out[5] = asuint(data.shape.matrix[data.index].x);

   data.small.kind = .G;
   data.small.g = 0x1122_3344_5566_7788;
   out[6] = data.small.c;
   out[7] = data.small.b[data.index];
   out[8] = data.small.a;
   data.small.b[2] = 0xAABB;
   out[9] = cast,trunc(u32) (data.small.g >> 32);

   data.outer.kind = .Many;
   data.outer.many[data.index].kind = .D;
   data.outer.many[data.index].d = 2.5;
   out[10] = xx (data.outer.many[1].g >> 32);
   data.outer.many[0] = .{ kind = .F, f = .{ -1, 2, -3 } };
   out[11] = cast,no_check(u32) cast(s32) data.outer.many[0].f.z;

   pointer := *data.shape.nested;
   pointer.b = 77;
   out[12] = data.shape.nested.b;
   AtomicAdd(*data.shape.nested.b, 3, .Relaxed);
   out[13] = data.shape.nested.b;
} @compute @1

// a local variable cant be reinterpreted with a pointer in spirv
TestUnionLocal :: (data: *TestUnionData) {
   using spirvIntrinsics;
   out := data.out;
   index := data.index;

   s: TestUnionShape;
   out[0] = asuint(s.radius);
   s.bits = 0x4049_0FDB;
   out[1] = asuint(s.radius);
   s.kind = .Nested;
   s.nested.a = .{ 1, 2, 3 };
   s.nested.c = .[4, 5, 6];
   s.nested.b = 9;
   s.nested.c[index] += 100;
   s.nested.a.z = data.one;
   for s.nested.c        out[2 + it_index] = xx it;
   for * s.nested.c      it.* += 1;
   out[5] = cast,trunc(u32) s.nested.c[index];
   out[6] = asuint(s.matrix[0].z);
   out[7] = asuint(s.matrix[index].y);
   out[9] = s.nested.b;
   for column: 0..2  s.matrix[column] = f32x3.{ 1, 2, 3 } * cast(f32) (column + 1);
   s.matrix[index] = .{ 7, 8, 9 };
   v := s.matrix * f32x3.{ 0, data.one, 0 };
   out[8] = asuint(v.x + v.y + v.z);
   out[10] = xx s.kind;

   small: TestUnionSmall;
   out[11] = small.c;
   out[12] = xx small.kind;
   small.d = 1.0 / 3.0;
   out[13] = cast,trunc(u32) small.g;
   out[14] = cast,trunc(u32) (small.g >> 32);
   small.b[index] = 0xBEEF;
   out[15] = cast,trunc(u32) small.g;
   out[16] = cast,trunc(u32) (small.g >> 32);
   small.e = data.one > 0;
   out[17] = small.c;
   small.h = .{ false, true };
   out[18] = small.c;
   out[19] = ifx small.h.y && !small.e then cast(u32) 1 else 0;
   small.f = .{ -5, 6, -7 };
   out[20] = cast,no_check(u32) cast(s32) small.f.z;
   small.a = 0xEE;
   out[21] = small.c & 0xFF_FFFF;
   small.g = 0xFFEE_DDCC_BBAA_9988;
   out[22] = small.b[index];
   d := small.d;
   small.d = d;
   out[23] = cast,trunc(u32) (small.g >> 32);
} @compute @1

// between buffers and local variables, as values
TestUnionCopy :: (data: *TestUnionData) {
   using spirvIntrinsics;
   out := data.out;
   s := data.shapes[data.index];
   s.kind = .Color;
   out[0] = s.bits;
   s.bits += 1;
   data.shapes[0] = s;
   out[1] = data.shapes[0].bits;
   out[2] = TestUnionByValue(s);
   out[3] = TestUnionByValue(data.shapes[2]);
   out[4] = asuint(TestUnionReturn(data.one).half.y);
   TestUnionThroughPointer(*s);
   out[5] = s.bits;
   TestUnionIncrement(*s.bits);
   out[6] = s.bits;
   TestUnionMacro(*s.nested.b);
   out[7] = s.nested.b;

   many: [3] TestUnionShape;
   many[data.index] = data.shapes[1];
   many[data.index].half.x = 5;
   out[8] = asuint(many[1].half.x + many[1].half.y);
   out[9] = asuint(many[0].radius + many[2].radius);
   copies := many;
   out[10] = copies[data.index].bits;

   pair: TestUnionPair;
   pair.shape = s;
   pair.kind = .Box;
   pair.half = f32x2.{ data.one, 3 };
   out[11] = asuint(pair.half.y + pair.weight);
   out[12] = asuint(pair.shape.radius);
   out[13] = TestUnionPairByValue(pair, data.index);
} @compute @1

TestUnionByValue :: (s: TestUnionShape) -> u32 {
   using spirvIntrinsics;
   if s.kind == {
      case .Color; return s.bits;
      case .Box;   return asuint(s.half.x);
   }
   return cast(u32) s.nested.c[1];
}

TestUnionPairByValue :: (p: TestUnionPair, index: s32) -> u32 {
   using spirvIntrinsics;
   return p.shape.bits + asuint(p.matrix[index].x);
}

TestUnionReturn :: (x: f32) -> TestUnionShape {
   return TestUnionShape.{ kind = .Box, half = f32x2.{ x, x * 3 } };
}

TestUnionThroughPointer :: (s: *TestUnionShape) {
   s.bits *= 2;
   s.kind = .Box;
}

TestUnionIncrement :: (x: *u32) { x.* += 1; }
TestUnionMacro :: (x: *u32) #expand { x.* += 5; }

// the declarations and the struct literals
TestUnionValues :: (data: *TestUnionData) {
   using spirvIntrinsics;
   out := data.out;
   x := data.one;

   a: TestUnionShape = .{ .Color, 5 };
   b := TestUnionShape.{ kind = .Box, half = .{ 1, 2 } };
   c := TestUnionShape.{ half = f32x2.{ x, 2 }, kind = .Box };
   d := TestUnionShape.{ .Circle, x + 1 };
   e := TestUnionShape.{ kind = .Nested, nested = TestUnionNested.{ a = f32x3.{ x, 2, 3 }, c = .[1, 2, 3] } };
   out[0] = a.bits + xx a.kind;
   out[1] = asuint(b.half.y);
   out[2] = asuint(c.half.x);
   out[3] = asuint(d.radius);
   out[4] = xx e.nested.c[data.index];
   out[5] = asuint(e.nested.a.x);
   out[6] = e.nested.b;

   f := TestUnionSmall.{ .D, 1.5 };
   g := TestUnionSmall.{ kind = .B, b = .[1, 2, 3] };
   h := TestUnionSmall.{ .E, true };
   i := TestUnionSmall.{ kind = .D, d = x };
   out[7]  = cast,trunc(u32) (f.g >> 32);
   out[8]  = g.b[data.index];
   out[9]  = g.c;
   out[10] = h.a;
   out[11] = cast,trunc(u32) (i.g >> 32);

   o: TestUnionOuter;
   out[12] = asuint(o.pair.weight);
   out[13] = asuint(o.pair.radius);
   out[14] = xx o.kind;
   o.many[data.index] = f;
   out[15] = xx (o.many[data.index].g >> 32);
   out[16] = xx o.many[data.index].kind;
   o.shape.nested.c[2] = -1;
   o.pair.weight = 8;
   out[17] = xx o.kind;

   n: TestUnionAnonymous;
   n.r = x;
   n.y = 4;
   n.tag = .Color;
   n.u = 0x0403_0201;
   out[18] = n.c;
   out[19] = n.x;
   out[20] = n.bytes.z;
   out[21] = asuint(n.f);
   out[22] = n.before + n.after + xx n.tag;
   n.bytes.w = 0xFF;
   out[23] = n.u;
   data.anonymous = n;
   out[24] = data.anonymous.x + data.anonymous.bytes.y;
} @compute @1

TestUnionPointers :: (data: *TestUnionData) {
   out := data.out;
   local := data.pointer;
   out[0] = local.view[data.index];
   out[1] = xx local.view.count;
   for local.view      out[2] += it;
   for * local.view    it.* += 1;
   out[3] = data.pointer.view[2];
   out[4] = data.pointer.view.data[0];

   local.kind = .Pointer;
   local.pointer = data.values;
   out[5] = local.pointer.*;
   out[6] = local.pointer[data.index];
   local.pointer += 1;
   out[7] = local.pointer.*;
   local.address += 4;
   out[8] = local.pointer.*;
   local.pointer.* = 99;
   out[9] = data.values[2];

   data.pointer.kind = .Pointer;
   data.pointer.pointer = *data.values[1];
   data.pointer.pointer[2] = 55;
   out[10] = data.values[3];
   n := TestUnionPointer.{ .Pointer, data.values };
   out[11] = n.pointer[data.index];
} @compute @1

TestUnionShared :: (data: *TestUnionData) {
   using spirvIntrinsics;
   shared: TestUnionShape; @workgroup
   shared.kind = .Nested;
   shared.nested.c[data.index] = 5;
   shared.nested.a = f32x3.{ data.one, 1, 2 };
   s := shared;
   data.out[0] = cast,trunc(u32) s.nested.c[data.index];
   data.out[1] = asuint(shared.half.x);
   data.out[2] = xx shared.kind;
   using shared;
   nested.b = 3;
   data.out[3] = shared.nested.b;
} @compute @1

// different structs that have the same name
TestSameNameFloat :: (x: f32) -> f32 { Local :: struct { value: f32; } l: Local; l.value = x; return l.value; }
TestSameNameInteger :: (x: s32) -> s32 { Local :: struct { value: s32; } l: Local; l.value = x; return l.value; }
TestSameNameStructs :: (data: *TestUnionData) {
   using spirvIntrinsics;
   data.out[0] = asuint(TestSameNameFloat(data.one)) + asuint(TestSameNameInteger(data.index));
} @compute @1

// the payload is not in buffer memory either
TestUnionPayload :: struct { shape: TestUnionShape; depth: s32; }

TestUnionRgen :: (data: *TestUnionData) {
   using spirvIntrinsics;
   payload: TestUnionPayload; @payload
   payload.shape.kind = .Box;
   payload.shape.half = .{ 1, 2 };
   TraceRay(0x1234_5678_9ABC, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   if (payload.shape.kind == .Color)  data.out[0] = payload.shape.bits;
} @rgen

TestUnionRchit :: (data: *TestUnionData) {
   using spirvIntrinsics;
   payload: TestUnionPayload; @payloadin
   if (payload.shape.kind == .Box)  payload.shape = .{ .Color, 5 };
   payload.shape.bits += asuint(payload.shape.radius);
} @rchit

//
// pointers to matrices. the stride of the columns has to be given to them (see GetPointerWithMatrixLayout in compiler.jai)
//

TestMatrixUnion :: union kind: enum u32 { Matrices; Number; } {
   .Matrices ,, matrices: [2] mat3;
   .Number   ,, number:   u32;
}

TestMatrixPointersData :: struct {
   index:    s32;
   one:      s32;
   matrix:   *mat3;           // 2 of them
   view:     [] mat3;
   arrays:   *[2] mat3;       // 2 of them
   grid:     *[2][3] mat3;
   small:    *mat2;
   big:      *mat4;
   rows3:    *f32x3x4;
   numbers:  *f32;
   saved:    *mat3;
   savedArray: *[2] mat3;
   inside:   mat3;
   matrixUnion: TestMatrixUnion;
   out:      *f32x3;
}

TestMatrixSum :: (m: mat3) -> f32x3 { return m[0] + m[1] * 10.0 + m[2] * 100.0; }
TestMatrixSumOfPointer :: (m: *mat3) -> f32x3 { return m[0][0] + m.*[1] * 10.0 + m.*[2] * 100.0; }
TestMatrixSecond :: (m: *mat3) -> *mat3 { return m + 1; }
TestMatrixSumMacro :: (m: *mat3) -> f32x3 #expand { return TestMatrixSum(m.*); }

TestMatrixPointerReads :: (data: *TestMatrixPointersData) {
   using spirvIntrinsics;
   i := data.index;
   out := data.out;

   out[0] = TestMatrixSum(data.matrix.*);
   out[1] = TestMatrixSum(data.matrix[i]);
   out[2] = TestMatrixSum((data.matrix + data.one).*);
   out[3] = data.matrix[i][2];
   out[4] = data.matrix.*[data.one];
   out[5].x = data.matrix[i][data.one].z;
   out[5].y = data.matrix.*[2].y;
   out[6] = TestMatrixSum(data.view[i]);
   out[7] = data.view[data.one][i + 1];
   for data.view   out[8] += TestMatrixSum(it) * cast(f32) (it_index + 1);
   for * data.view out[9] += TestMatrixSum(it.*) * cast(f32) (it_index + 1);

   array := data.arrays.*;
   out[10] = TestMatrixSum(array[i]);
   out[11] = TestMatrixSum(data.arrays.*[data.one]);
   out[12] = TestMatrixSum(data.arrays[data.one][i]);
   out[13] = data.arrays[data.one][data.one][2];
   for data.arrays.* out[14] += TestMatrixSum(it) * cast(f32) (it_index + 1);
   out[15] = TestMatrixSum(data.grid.*[data.one][2]);
   out[16] = data.grid.*[data.one][i][data.one];

   m2 := data.small.*;
   out[17].x = m2[0].x + m2[1].x * 10.0;
   out[17].y = data.small[data.one][1].y;
   m4 := data.big.*;
   out[18].x = m4[0].x + m4[1].y * 10.0 + m4[2].z * 100.0 + m4[3].w * 1000.0;
   out[18].y = data.big[data.one][3].w;
   m34 := data.rows3.*;
   out[19] = m34[0] + m34[1] * 10.0 + m34[2] * 100.0 + m34[3] * 1000.0;

   // from a cast, a choice, a local variable, a procedure, a macro
   out[20] = TestMatrixSum((cast(*mat3) data.numbers).*);
   chosen := data.view.data;
   if (data.index > 0) chosen = data.matrix;
   out[21] = TestMatrixSum(chosen.*);
   chosen += 1;
   out[22] = chosen.*[2];
   out[23] = TestMatrixSumOfPointer(data.matrix + i);
   out[24] = TestMatrixSum(TestMatrixSecond(data.matrix).*);
   out[25] = TestMatrixSumMacro(data.matrix + i);
   out[26] = TestMatrixSumOfPointer(*data.inside);

   // the address of a member, stored and loaded back
   data.saved = *data.inside;
   out[27] = TestMatrixSum(data.saved.*);
   data.saved = *data.matrixUnion.matrices[data.one];
   out[28] = TestMatrixSum(data.saved.*);
   data.savedArray = *data.matrixUnion.matrices;
   out[29] = TestMatrixSum(data.savedArray.*[i]);
   column := *data.matrix[data.one][2];
   out[30] = column.*;
   out[31] = TestMatrixSum(data.matrixUnion.matrices[i]);
} @compute @1

TestMatrixPointerWrites :: (data: *TestMatrixPointersData) {
   using spirvIntrinsics;
   i := data.index;

   m := data.view[data.one];
   (data.matrix + i).* = m;
   data.view[i][data.one] = .{ 1, 2, 3 };
   data.view[data.one][2].y += 5.0;
   (data.matrix + 1 - i).*[2] *= 2.0;
   array: [2] mat3;
   array[0] = m;
   array[1] = data.inside;
   (data.arrays + data.one).* = array;
   data.arrays.*[i] = m;
   data.grid.*[data.one][i] = m;
   data.grid.*[i][2][data.one] = .{ 4, 5, 6 };
   for * data.grid.*[i] { it.*[0].x = cast(f32) it_index; }
   for * data.view { it.*[2].z = cast(f32) (it_index + 20); }

   small := data.small.*;
   (data.small + data.one).* = small;
   big := data.big.*;
   (data.big + data.one).* = big;
   data.big.*[3].w = 77.0;
   rows3 := data.rows3.*;
   (data.rows3 + data.one).* = rows3;

   data.saved = *data.inside;
   data.saved.* = m;
   data.saved = *data.matrixUnion.matrices[i];
   data.saved.*[1] = .{ 7, 8, 9 };
} @compute @1

// the data of the shader is a matrix itself
TestMatrixPointerData :: (data: *mat3) {
   using spirvIntrinsics;
   m := data.*;
   (data + 1).* = m;
   data.*[2] = m[1] + m[2] * 10.0;
} @compute @1


//
// ifx between pointers
//

TestIfxNode :: struct {
   value:   f32;
   next:    *TestIfxNode;
   matrix:  mat3;
}

TestIfxPointersData :: struct {
   index:    s32;
   a:        *f32;            // 4 of them
   b:        *f32;            // 4 of them
   nodeA:    *TestIfxNode;
   nodeB:    *TestIfxNode;
   matrices: *mat3;           // 2 of them
   arrayA:   *[3] f32;
   arrayB:   *[3] f32;
   viewA:    [] f32;
   viewB:    [] f32;
   pointers: [2] *f32;
   indirect: **f32;
   counter:  *u32;            // 2 of them
   saved:    *f32;
   out:      *f32;
}

TestIfxChoose :: (condition: bool, a: *f32, b: *f32) -> *f32 { return ifx condition then a else b; }
TestIfxRead :: (p: *f32) -> f32 { return p[1]; }
TestIfxReadMacro :: (p: *f32) -> f32 #expand { return p[2]; }

TestIfxPointers :: (data: *TestIfxPointersData) {
   using spirvIntrinsics;
   first := data.index == 0;
   out := data.out;

   chosen := ifx first then data.a else data.b;
   out[0] = chosen.*;
   out[1] = chosen[1];
   out[2] = (ifx first then data.a else data.b).*;
   out[3] = (ifx first then data.a else data.b)[2];
   out[4] = ((ifx first then data.a else data.b) + 3).*;
   out[5] = (ifx first then data.a + 1 else *data.b[2]).*;

   // to a struct, a matrix, an array
   node := ifx first then data.nodeA else data.nodeB;
   out[6] = node.value;
   out[7] = (ifx first then data.nodeB else data.nodeA).value;
   out[8] = (ifx first then data.nodeA else data.nodeB).next.value;
   out[9] = node.matrix[2].y;
   out[10] = (ifx first then data.nodeA.next else *data.nodeA.next.*).matrix[1].z;
   matrix := ifx first then data.matrices else data.matrices + 1;
   m := matrix.*;
   out[11] = m[0].x + m[1].y * 10.0 + m[2].z * 100.0;
   out[12] = matrix.*[2].x;
   out[13] = (ifx first then *data.nodeA.matrix else data.matrices).*[1].y;
   out[14] = (ifx first then data.arrayA else data.arrayB).*[2];
   for (ifx first then data.arrayA else data.arrayB).*  out[15] += it;

   // null, a pointer as the condition, one in the other
   maybe := ifx first then data.a else null;
   out[16] = ifx maybe then 1.0 else 2.0;
   // only the chosen branch is evaluated, the other one would read null
   out[17] = ifx maybe != null then maybe.* else -1.0;
   out[18] = (ifx data.nodeB.next then data.nodeB.next else data.nodeB).value;
   out[19] = (ifx first then data.a else ifx data.index == 1 then data.b else null).*;

   // a procedure, a macro, a cast, a pointer to a pointer, an array of pointers
   out[20] = TestIfxChoose(first, data.a, data.b).*;
   out[21] = TestIfxRead(ifx first then data.b else data.a);
   out[22] = TestIfxReadMacro(ifx first then data.b else data.a);
   out[23] = cast(f32) (cast(*u32) (ifx first then data.a else data.b)).*;
   indirect := ifx first then data.indirect else *data.a;
   out[24] = indirect.*.*;
   out[25] = (ifx first then data.pointers[0] else data.pointers[1]).*;
   out[26] = (ifx first then data.pointers else data.pointers)[data.index].*;

   // array views
   view := ifx first then data.viewA else data.viewB;
   out[27] = view[1] + cast(f32) view.count;
   for ifx first then data.viewB else data.viewA  out[28] += it;

   // writes
   (ifx first then data.a else data.b).* = 50.0;
   (ifx first then data.a else data.b)[1] += 7.0;
   (ifx first then data.nodeA else data.nodeB).matrix[1].x = 51.0;
   (ifx first then data.matrices + 1 else data.matrices).*[2] = f32x3.{ 52, 53, 54 };
   chosen += 2;
   chosen.* = 55.0;
   data.saved = ifx first then *data.b[3] else data.a + 3;
   data.saved.* *= 2.0;
   out[29] = cast(f32) AtomicAdd(ifx first then data.counter else data.counter + 1, 5);

   nothing := ifx first then data.nodeA else data.nodeA.next.next;
   out[30] = ifx nothing then nothing.value else -2.0;
} @compute @1


//
// pointers to arrays of pointers
//

TestPointerToArrayNode :: struct {
   value: f32;
   links: *[2] *TestPointerToArrayNode;
}

TestPointerToArrayUnion :: union kind: enum u32 { Pointers; Number; } {
   .Pointers ,, pointers: *[2] *f32;
   .Number   ,, number:   u32;
}

TestPointerToArrayData :: struct {
   index:    s32;
   one:      s32;
   pointers: *[2] *f32;       // 2 of them
   nested:   *[2][2] *f32;
   indirect: **[2] *f32;
   views:    *[2] [] f32;
   view:     [] [2] *f32;     // 2 of them
   matrices: *[2] *mat3;
   node:     *TestPointerToArrayNode;
   address:  *u64;            // the same memory as pointers
   inside:   [2] *f32;
   array:    [2] *[2] *f32;
   saved:    *[2] *f32;
   u:        TestPointerToArrayUnion;
   out:      *f32;
}

TestPointerToArrayRead  :: (p: *[2] *f32, i: s32) -> f32 { return p.*[i].*; }
TestPointerToArrayMacro :: (p: *[2] *f32, i: s32) -> f32 #expand { return p.*[i][1]; }
TestPointerToArraySecond :: (p: *[2] *f32) -> *[2] *f32 { return p + 1; }

TestPointersToArraysOfPointers :: (data: *TestPointerToArrayData) {
   using spirvIntrinsics;
   i := data.index;
   out := data.out;

   out[0] = data.pointers.*[1].*;
   out[1] = data.pointers.*[i].*;
   out[2] = data.pointers.*[i][1];
   out[3] = (data.pointers + 1).*[i].*;
   p := data.pointers.*[i];
   out[4] = p.*;
   out[5] = data.nested.*[data.one][i].*;
   out[6] = data.indirect.*.*[i].*;
   out[7] = data.views.*[i][data.one] + cast(f32) data.views.*[1].count;
   out[8] = data.view[data.one][i].*;
   m := data.matrices.*[i].*;
   out[9] = m[0].x + m[1].y * 10.0 + m[2].z * 100.0;
   out[10] = data.matrices.*[1].*[2].x;
   out[11] = data.node.links.*[i].value;
   out[12] = data.node.links.*[0].links.*[i].value;
   out[13] = (cast(*[2] *f32) data.address).*[i].*;
   out[14] = data.array[data.one].*[i].*;

   array := data.pointers.*;
   out[15] = array[i].*;
   for data.pointers.*        out[16] += it.*;
   for data.view              out[17] += it[0].* + it[1].*;
   for * data.view            out[18] += it.*[i].*;
   out[19] = TestPointerToArrayRead(data.pointers, i);
   out[20] = TestPointerToArrayMacro(data.pointers, i);
   out[21] = TestPointerToArraySecond(data.pointers).*[i].*;
   out[22] = (ifx i == 0 then data.pointers else data.pointers + 1).*[1].*;
   data.saved = *data.inside;
   out[23] = data.saved.*[i].*;
   out[24] = data.u.pointers.*[i].*;
   out[25] = ifx data.pointers.*[i] == data.pointers.*[0] then 1.0 else 2.0;

   // writes, to what the pointers point to and to the pointers
   data.pointers.*[i].* = 60.0;
   data.pointers.*[i][1] += 3.0;
   data.node.links.*[i].value = 61.0;
   data.inside = data.pointers.*;
   data.nested.*[0] = data.inside;
   data.saved.*[i] = data.pointers.*[0] + 1;
   data.view[i][0] = data.pointers.*[1];
   data.pointers.*[1 - i] = *data.node.value;
   data.saved = data.indirect.*;
} @compute @1

// the data of the shader is an array of pointers
TestPointerToArrayAsData :: (data: *[2] *f32) {
   using spirvIntrinsics;
   data.*[1].* = data.*[0].* + data.*[0][1];
} @compute @1

// every way a struct can point to itself, whichever of these types is written first (see DeclareRecursivePointers in compiler.jai)
TestRecursiveOwner :: struct {
   owner:  *TestRecursiveNode;
   others: *[2] *TestRecursiveOther;
   weight: f32;
   count:  s32;
}

TestRecursiveNode :: struct {
   value:    f32;
   inside:   TestRecursiveOwner;
   indirect: **TestRecursiveNode;
   children: [] TestRecursiveNode;
   links:    [] *TestRecursiveNode;
   pair:     *[2] *TestRecursiveNode;
}

TestRecursiveOther :: struct {
   inside: TestRecursiveOwner;
   nodes:  [] [2] *TestRecursiveNode;
}

TestRecursiveData :: struct {
   owner: *TestRecursiveOwner;
   index: s32;
   out:   *f32;
}

TestRecursiveTypes :: (data: *TestRecursiveData) {
   using spirvIntrinsics;
   i := data.index;
   node := data.owner.owner;
   data.out[0] = node.value;
   data.out[1] = node.inside.weight + node.inside.owner.value;
   data.out[2] = node.indirect.*.value;
   data.out[3] = node.children[i].value;
   data.out[4] = node.links[i].value;
   data.out[5] = node.pair.*[i].inside.weight;
   data.out[6] = data.owner.others.*[i].inside.weight;
   data.out[7] = data.owner.others.*[0].nodes[i][1].value;
   local := data.owner.*;
   data.out[8] = local.weight + local.owner.value;
   local.weight = 70.0;
   node.pair.*[i].inside = local;
} @compute @1


// Unsupported.
// Each entry point below is valid Jai that the backend rejects on purpose, with an error message that explains why.
// They either need information the jai compiler doesnt give to the metaprogram, or something spirv doesnt allow.
// Set ENABLE_UNSUPPORTED to true to see the error messages.
//
ENABLE_UNSUPPORTED :: false;

#if ENABLE_UNSUPPORTED {

// the jai compiler doesnt resolve identifiers inside untyped struct literals (resolved_declaration is null). write the type: f32x4.{ ... }
UnsupportedUntypedLiteralWithRuntimeValues :: (v: TestOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   x := v.uv.x;
   return .{ x, x, x, 1 };
} @fragment

// same as above, but nested inside a typed literal.
UnsupportedNestedUntypedLiteralWithRuntimeValues :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   t := TestInner.{ data.f, .{ data.i, data.i, data.i } };
} @mesh @1_1_1 @1_1 @triangles

TEST_RUN :: #run (3 + 4);

// the jai compiler doesnt give the result of #run to the metaprogram.
// (it does replace the constant with its value when the constant is implicitly converted to a smaller type, data.i = TEST_RUN; works. but that is not something to rely on)
UnsupportedRunConstant :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   x := TEST_RUN;
   data.i = xx x;
} @mesh @1_1_1 @1_1 @triangles

TestUserOperatorStruct :: struct { a: s32; }
operator + :: (x: TestUserOperatorStruct, y: TestUserOperatorStruct) -> TestUserOperatorStruct { return .{ x.a + y.a }; }

// the jai compiler doesnt tell the metaprogram which operator procedure an operator calls
UnsupportedUserOperator :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   a, b: TestUserOperatorStruct;
   c := a + b;
   data.i = c.a;
} @mesh @1_1_1 @1_1 @triangles

UnsupportedRecursion :: (x: s32) -> s32 {
   using spirvIntrinsics;
   if x <= 0 return 0;
   return UnsupportedRecursion(x - 1) + 1;
}

// spirv doesnt allow recursion
UnsupportedRecursiveCall :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = UnsupportedRecursion(data.i);
} @mesh @1_1_1 @1_1 @triangles

UnsupportedUsingParameterHelper :: (using data: *TestData) -> s32 { return i; }

// the jai compiler doesnt mark the parameters that are using, so the members cant be found
UnsupportedUsingParameter :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.i = UnsupportedUsingParameterHelper(data);
} @mesh @1_1_1 @1_1 @triangles

// a pointer parameter is a pointer to a local variable or a buffer pointer, it cant be both in the same entry point
UnsupportedPointerToLocalAndBufferPassed :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   local: TestInner;
   TestTouchInner(*local);
   TestTouchInner(data.inner);
} @mesh @1_1_1 @1_1 @triangles

UnsupportedSetBoth :: (inner: *TestInner, value: *f32) { inner.value = 1; value.* += inner.value; }

// spirv assumes that two pointers given to a procedure dont point to the same memory (the jai compiler would read value after inner.value was written).
// the backend only allows pointer arguments that point to different variables
UnsupportedAliasingPointerArguments :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   local: TestInner;
   UnsupportedSetBoth(*local, *local.value);
   data.f = local.value;
} @mesh @1_1_1 @1_1 @triangles

UnsupportedPassCodeHelper :: (data: *TestData) #expand {
   using spirvIntrinsics;
   TestInsertCode(data, #code { if data.i > 0  return; });
}

// jai returns from the procedure here, not from the macro the code is written in. the backend only knows where the return goes in the measured cases
UnsupportedReturnInCodeFromMacro :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   UnsupportedPassCodeHelper(data);
   data.f = 1;
} @mesh @1_1_1 @1_1 @triangles

UnsupportedUsingCallHelper :: (data: *TestData) -> *TestInner { data.i += 1; return data.inner; }

// the call would have to be evaluated once and stored, the backend evaluates the expression of a using at every use
UnsupportedUsingCall :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   using UnsupportedUsingCallHelper(data);
   value = 1;
   data.f = value;
} @mesh @1_1_1 @1_1 @triangles

// the vectors are structs for jai, cast,force reinterprets the bits of a struct but converts the value of a scalar, and what it will mean for real vector types isnt known.
// use vectorcast(f32x2, v) to convert each component, or asfloat(v) to reinterpret the bits
UnsupportedVectorCast :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   data.v2 = cast,force(f32x2) s32x2.{ data.i, 1 };
} @mesh @1_1_1 @1_1 @triangles

// the members of a union would need different locations and interpolation
UnsupportedUnionOut :: struct { shape: TestUnionShape; }
UnsupportedUnionStageOutput :: (o: [] UnsupportedUnionOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   o[0].shape.radius = 1;
} @mesh @1_1_1 @1_1 @triangles

// a member of a union that is not in buffer memory is not a pointer in spirv
UnsupportedUnionMemberAtomic :: (data: *TestUnionData) {
   using spirvIntrinsics;
   shared: TestUnionShape; @workgroup
   AtomicAdd(*shared.bits, 1, .Relaxed);
} @compute @1

// jai writes the default values of all the members of the union in order in a struct literal, so it gets the one of the last member and not the one its tag selects
UnsupportedUnionDefault :: union kind: TestUnionKind { .Circle ,, radius: f32 = 1; .Color ,, bits: u32 = 5; }
UnsupportedUnionDefaultInLiteral :: (data: *TestUnionData) {
   using spirvIntrinsics;
   x := UnsupportedUnionDefault.{};
   data.out[0] = x.bits;
} @compute @1

// without a tag it isnt defined which default value the union gets
UnsupportedUntaggedUnion :: union { a: u32 = 5; b: f32; }
UnsupportedUntaggedUnionDefault :: (data: *TestUnionData) {
   using spirvIntrinsics;
   x: UnsupportedUntaggedUnion;
   data.out[0] = x.a;
} @compute @1

// the members of a spirv struct cant overlap. use a union
UnsupportedOverlayStruct :: struct { a: u32; #overlay (a) b: f32; }
UnsupportedOverlay :: (data: *TestUnionData) {
   using spirvIntrinsics;
   x: UnsupportedOverlayStruct;
   x.b = 1;
   data.out[0] = x.a;
} @compute @1

UnsupportedAddOne :: (x: *s32) { x.* += 1; }

// spirv only allows a workgroup variable itself to be passed, and it cant be copied since it is shared
UnsupportedPointerIntoWorkgroupPassed :: (data: *TestComputeData) {
   using spirvIntrinsics;
   counters: [4] s32; @workgroup
   UnsupportedAddOne(*counters[1]);
} @compute @64

// a workgroup variable is shared by all the invocations of the workgroup, they would all initialize it
UnsupportedWorkgroupInitializer :: (data: *TestComputeData) {
   using spirvIntrinsics;
   counter: u32 = 0; @workgroup
   AtomicAdd(*counter, 1);
} @compute @64

// a builtin can only be used in the stages that have it. there is no hit in a miss shader.
UnsupportedBuiltinInWrongStage :: (data: *TestRayBuiltinsData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payloadin
   data.uints[0] = hitkind;
} @rmiss

// spirv doesnt allow pointers to Function storage class (local variables) to be stored or passed around.
UnsupportedPointerToLocal :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   x: f32 = 1;
   px := *x;
   px.* = 2;
   data.f = px.*;
} @mesh @1_1_1 @1_1 @triangles

// a pointer to a local (workgroup...) variable cant be chosen at runtime, choose the value instead
UnsupportedIfxPointerToLocalMacro :: (a: *f32, b: *f32, condition: bool) -> f32 #expand { return (ifx condition then a else b).*; }
UnsupportedIfxPointerToLocal :: (data: *TestIfxPointersData) {
   using spirvIntrinsics;
   x: f32 = 1;
   y: f32 = 2;
   data.out.* = UnsupportedIfxPointerToLocalMacro(*x, *y, data.index > 0);
} @compute @1


// the task payload is read only in mesh shaders
UnsupportedTaskPayloadWriteInMesh :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   payload.count = 1;
} @mesh @1 @3_1 @triangles

UnsupportedTaskPayloadCompoundWriteInMesh :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   payload.count += 1;
} @mesh @1 @3_1 @triangles

UnsupportedAtomicLoadRelease :: (data: *TestComputeData) {
   using spirvIntrinsics;
   AtomicLoad(*data.sum, .Release);
} @compute @1

UnsupportedAtomicStoreAcquire :: (data: *TestComputeData) {
   using spirvIntrinsics;
   AtomicStore(*data.sum, 1, .AcquireRelease);
} @compute @1

UnsupportedAtomicRuntimeSemantics :: (data: *TestComputeData) {
   using spirvIntrinsics;
   semantics := ifx data.sum == 0 then MemorySemantics.Acquire else .Relaxed;
   AtomicAdd(*data.sum, 1, semantics);
} @compute @1

UnsupportedTaskPayloadAtomicStoreInMesh :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   AtomicStore(*payload.count, 1);
} @mesh @1 @3_1 @triangles

UnsupportedTaskPayloadAtomicInMesh :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   AtomicAdd(*payload.count, 1);
} @mesh @1 @3_1 @triangles

// a task payload is shared by all the invocations of the workgroup
UnsupportedTaskPayloadInitializer :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload = .{}; @taskpayload
   EmitMeshTasks(1, 1, 1, *payload);
} @task @1

// an entry point can have one task payload
UnsupportedTwoTaskPayloads :: (data: *TestTaskData) {
   using spirvIntrinsics;
   a: TestTaskPayload; @taskpayload
   b: TestTaskPayload; @taskpayload
   EmitMeshTasks(1, 1, 1, *a);
} @task @1

// the task payload only exists in task and mesh shaders
UnsupportedTaskPayloadInCompute :: (data: *TestComputeData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
} @compute @1

// EmitMeshTasks only exists in task shaders
UnsupportedEmitMeshTasksInMesh :: (o: [] TestTaskMeshOut, p: [] TestTaskMeshPrimitive, data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1);
} @mesh @1 @3_1 @triangles

// the payload of EmitMeshTasks has to be the variable itself (spirv requires the result of an OpVariable)
UnsupportedEmitMeshTasksMemberOfPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   payload: TestTaskPayload; @taskpayload
   EmitMeshTasks(1, 1, 1, *payload.count);
} @task @1

// the payload of EmitMeshTasks has to be a @taskpayload variable
UnsupportedEmitMeshTasksBufferPayload :: (data: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1, data.values);
} @task @1

// a task shader must end with EmitMeshTasks
UnsupportedTaskWithoutEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   data.count = 1;
} @task @1

UnsupportedTaskReturn :: (data: *TestTaskData) {
   using spirvIntrinsics;
   if (data.count == 0) return;
   EmitMeshTasks(1, 1, 1);
} @task @1

// a task shader takes only the data pointer
UnsupportedTaskParameters :: (a: *TestTaskData, b: *TestTaskData) {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1);
} @task @1


// the instructions that end the invocation (other than return) work like abort(), they cant run the defers that are pending
UnsupportedDeferBeforeEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   EmitMeshTasks(1, 1, 1);
} @task @1

UnsupportedDeferBeforeConditionalEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   if (data.count > 3) EmitMeshTasks(3, 1, 1);
   EmitMeshTasks(1, 1, 1);
} @task @1

UnsupportedEmitsHelper :: () {
   using spirvIntrinsics;
   EmitMeshTasks(1, 1, 1);
}

UnsupportedDeferInCallerOfEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   UnsupportedEmitsHelper();
} @task @1

UnsupportedEmitsThroughHelper :: () {
   using spirvIntrinsics;
   UnsupportedEmitsHelper();
}

UnsupportedDeferInCallerOfCallerOfEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   UnsupportedEmitsThroughHelper();
} @task @1

UnsupportedDeferInHelperOfEmitMeshTasks :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   EmitMeshTasks(1, 1, 1);
}

UnsupportedDeferInCalledProcedure :: (data: *TestTaskData) {
   using spirvIntrinsics;
   UnsupportedDeferInHelperOfEmitMeshTasks(data);
} @task @1

UnsupportedBacktickedDeferHelper :: (data: *TestTaskData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   defer,scope(caller) data.count = 1;
}

UnsupportedBacktickedDefer :: (data: *TestTaskData) {
   using spirvIntrinsics;
   UnsupportedBacktickedDeferHelper(data);
   EmitMeshTasks(1, 1, 1);
} @task @1

// defer,scope(caller) is only supported in the top level of a macro
UnsupportedScopedDeferInBlockHelper :: (data: *TestData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   if data.i > 0 {
      defer,scope(caller) data.i = 1;
   }
}

UnsupportedScopedDeferInBlock :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   UnsupportedScopedDeferInBlockHelper(data);
} @mesh @1_1_1 @1_1 @triangles

// a defer,scope(caller) after a return of the macro only runs if the macro didnt return before it. when the scope of the caller ends that isnt known anymore
UnsupportedScopedDeferAfterReturnHelper :: (data: *TestData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   if data.i > 0 return;
   defer,scope(caller) data.i = 1;
}

UnsupportedScopedDeferAfterReturn :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   UnsupportedScopedDeferAfterReturnHelper(data);
} @mesh @1_1_1 @1_1 @triangles

// the scope is only known when it is the caller of the macro the defer is in, not a scope that is passed on (here the caller of the outer macro)
UnsupportedScopedDeferPassedScopeInner :: (data: *TestData, outer: Scope) #expand {
   using spirvIntrinsics;
   defer,scope(outer) data.i = 1;
}

UnsupportedScopedDeferPassedScopeOuter :: (data: *TestData, caller := #scope_caller) #expand {
   using spirvIntrinsics;
   UnsupportedScopedDeferPassedScopeInner(data, caller);
}

UnsupportedScopedDeferPassedScope :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   UnsupportedScopedDeferPassedScopeOuter(data);
} @mesh @1_1_1 @1_1 @triangles

// outside of a macro, the defer would be for an outer scope of the procedure
UnsupportedScopedDeferOutsideOfMacro :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   using spirvIntrinsics;
   x := data.i;
   if x > 5 {
      defer,scope(#scope_ident(x)) data.i = 1;
   }
} @mesh @1_1_1 @1_1 @triangles

// the deferred EmitMeshTasks runs first, the other defer would still be pending
UnsupportedDeferredEmitMeshTasksBeforeDefer :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   defer EmitMeshTasks(1, 1, 1);
} @task @1

UnsupportedDeferWithIgnoreIntersection :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   IgnoreIntersection();
} @rahit

UnsupportedDeferWithTerminateRay :: (data: *TestTaskData) {
   using spirvIntrinsics;
   defer data.count = 1;
   TerminateRay();
} @rahit

// spirvIntrinsics is not a value, only its members are (using spirvIntrinsics; or spirvIntrinsics.x). the same for *spirvIntrinsics or passing it
UnsupportedIntrinsicsAsValue :: (o: [] TestOut, p: [] TestPrim, data: *TestData) {
   copy := spirvIntrinsics;
   data.u = copy.localinvocationindex;
} @mesh @1_1_1 @1_1 @triangles

}

TestTlasAddressData :: struct {
   tlases: *u64;
   index:  s32;
   hit:    bool;
}

// the tlas is any expression that gives a u64, not only a member of the shader data
TestRgenTlasAddressExpressions :: (data: *TestTlasAddressData) {
   using spirvIntrinsics;
   payload: TestRayPayload; @payload
   TraceRay(data.tlases[data.index], .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);

   address := data.tlases[0];
   TraceRay(address, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   TraceRay(ifx data.index > 0 then address else data.tlases[1], .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
   TraceRay(0x1234_5678_9ABC, .Opaque, 0xFF, 0, 0, 0, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000, *payload);
} @rgen

TestRayQueryTlasHelper :: (tlas: u64) -> bool {
   using spirvIntrinsics;
   q: RayQuery;
   RayQueryInitialize(*q, tlas, .Opaque, 0xFF, f32x3.{ 0, 0, 0 }, 0.001, f32x3.{ 0, 0, 1 }, 1000);
   while RayQueryProceed(*q) {}
   return RayQueryGetCommittedType(*q) == .Triangle;
}

// the address of the tlas goes through a procedure
TestComputeRayQueryTlasParameter :: (data: *TestTlasAddressData) {
   using spirvIntrinsics;
   data.hit = TestRayQueryTlasHelper(data.tlases[data.index]);
} @compute @1

// swizzling (see tests/cases/swizzle.jai) in the memory that only these stages have: mesh outputs, stage inputs, payloads and hit attributes
TestSwizzleOut :: struct {
   color:  f32x4;
   uv:     f32x3;
}

TestSwizzleVertex :: struct {
   position:  f32x3;
   uv:        f32x2;
}

TestSwizzleMeshData :: struct {
   vertices:  *TestSwizzleVertex;
   indices:   *u32;
   matrix:    mat4;
}

TestSwizzleMesh :: (o: [] TestSwizzleOut, p: [] TestPrim, data: *TestSwizzleMeshData) {
   using spirvIntrinsics;
   SetMeshOutputs(3, 1);
   for i: 0..2 {
      v := data.vertices[data.indices[i]];
      meshvertices[i].position.xyz = v.position;
      meshvertices[i].position.w = 1;
      o[i].color.zw = v.uv;
      o[i].color.yzw.x = v.position.yz.y;
      o[i].uv = .{ xy = v.uv, z = 1 };
      swizzle(*o[i].uv, "zx", swizzle(v.position, "xz"));
      swizzle(*meshvertices[i].position, "yx", data.matrix[1].yz);
   }
   meshtriangles[0] = .{ 0, 1, 2 };
} @mesh @1_1_1 @3_1 @triangles

TestSwizzleFragment :: (v: TestSwizzleOut, p: TestPrim, data: *TestData) -> f32x4 {
   using spirvIntrinsics;
   color: f32x4;
   color.xy = fragcoord.xy * v.uv.yz;
   color.zw = swizzle(v.color, "wx");
   color.xyz *= v.color.yzw;
   if (color.w > 0.5) return swizzle(color, "zyxw");
   return f32x4.{ xyz = v.color.xyz, w = 1 };
} @fragment

// color.xy and color.xz without a variable for the value
TestSwizzleRchit :: (data: *TestSwizzleMeshData) {
   using spirvIntrinsics;
   attributes: f32x2; @hitattribute
   incoming: TestRayPayload; @payloadin

   v0 := data.vertices[data.indices[0]];
   v1 := data.vertices[data.indices[1]];
   v2 := data.vertices[data.indices[2]];
   barycentrics := f32x3.{ x = 1 - attributes.x - attributes.y, yz = attributes };

   incoming.color.xy = v0.uv * barycentrics.x + v1.uv * barycentrics.y + v2.uv * barycentrics.z;
   incoming.color.yzw += v0.position;
   swizzle(*incoming.color, "xz", v0.uv * barycentrics.x + v1.uv * barycentrics.y);
   swizzle(*incoming.color.yzw, "zx", worldrayorigin.yz);
} @rchit
