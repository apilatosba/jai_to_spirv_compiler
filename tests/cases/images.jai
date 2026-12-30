//
// ImageRead, ImageReads32, ImageReadu32 and ImageWrite.
// stage 0 writes a value to a texel for each invocation. stage 1 reads the texel of another invocation and writes what it read, changed, to a second place.
// stage 2 checks the second place: every invocation its own texel, and then the first one the components of one texel, so a failure says what is wrong.
//

#scope_file

LAST :: IMAGE_TEST_INVOCATIONS - 1;

// 8x8 texels for the 64 invocations. x and y are different, and so are the two places
Texel :: (invocation: s32, place: s32) -> s32x2 { return s32x2.{ invocation % 8 + 3, invocation / 8 + 16 + place * 16 }; }

// all of these are exact, they are compared with ==
Float :: (invocation: s32) -> f32x4 { x := cast(f32) invocation; return f32x4.{ x + 0.25, -x, x * 1000000.0, x * 0.125 }; }
Int   :: (invocation: s32) -> s32x4 { return s32x4.{ invocation, -invocation, S32_MAX - invocation, S32_MIN + invocation }; }
Uint  :: (invocation: s32) -> u32x4 { x := cast(u32) invocation; return u32x4.{ x, U32_MAX - x, x << 26, x * x }; }

// every invocation found what it expected
ExpectAll :: (data: *ImageTestData, right: bool) {
   using spirvIntrinsics;
   if (right)  data.seen[localinvocationindex] = 1;
   WorkgroupBarrier();
   if (localinvocationindex != 0) return;

   count := 0;
   for data.seen  if (it == 1) count += 1;
   Expect(data, count, IMAGE_TEST_INVOCATIONS);
}

#scope_export

Images_Float :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(images[IMAGE_R32G32B32A32_SFLOAT], Texel(id, 0), Float(id));
      case 1;  ImageWrite(images[IMAGE_R32G32B32A32_SFLOAT], Texel(id, 1), ImageRead(images[IMAGE_R32G32B32A32_SFLOAT], Texel(LAST - id, 0)) * 2);
      case 2;
         ExpectAll(data, all(ImageRead(images[IMAGE_R32G32B32A32_SFLOAT], Texel(id, 1)) == Float(LAST - id) * 2));
         if (id != 0) return;
         texel := ImageRead(images[IMAGE_R32G32B32A32_SFLOAT], Texel(LAST - 3, 1)); // Float(3) * 2
         Expect(data, (texel.x * 10).(s64), 65);
         Expect(data, texel.y.(s64), -6);
         Expect(data, texel.z.(s64), 6000000);
         Expect(data, (texel.w * 100).(s64), 75);
   }
} @imagetest

Images_Int :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(images[IMAGE_R32G32B32A32_SINT], Texel(id, 0), Int(id));
      case 1;  ImageWrite(images[IMAGE_R32G32B32A32_SINT], Texel(id, 1), -ImageReads32(images[IMAGE_R32G32B32A32_SINT], Texel(LAST - id, 0)));
      case 2;
         ExpectAll(data, all(ImageReads32(images[IMAGE_R32G32B32A32_SINT], Texel(id, 1)) == -Int(LAST - id)));
         if (id != 0) return;
         texel := ImageReads32(images[IMAGE_R32G32B32A32_SINT], Texel(LAST - 3, 1)); // -Int(3)
         Expect(data, texel.x, -3);
         Expect(data, texel.y, 3);
         Expect(data, texel.z, -2147483644);
         Expect(data, texel.w, 2147483645);
   }
} @imagetest

// by the index in the heap
Images_Uint :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(IMAGE_R32G32B32A32_UINT, Texel(id, 0), Uint(id));
      case 1;  ImageWrite(IMAGE_R32G32B32A32_UINT, Texel(id, 1), ImageReadu32(IMAGE_R32G32B32A32_UINT, Texel(LAST - id, 0)) + 1);
      case 2;
         ExpectAll(data, all(ImageReadu32(IMAGE_R32G32B32A32_UINT, Texel(id, 1)) == Uint(LAST - id) + 1));
         if (id != 0) return;
         texel := ImageReadu32(IMAGE_R32G32B32A32_UINT, Texel(LAST - 63, 1)); // Uint(63) + 1
         Expect(data, texel.x, 64);
         Expect(data, texel.y, 4294967233);
         Expect(data, texel.z, 4227858433);
         Expect(data, texel.w, 3970);
   }
} @imagetest

// a normalized format is read and written as floats too. what is written is clamped to 0 and 1, and it is a multiple of 1 / 255
Images_Normalized :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(IMAGE_R8G8B8A8_UNORM, Texel(id, 0), f32x4.{ cast(f32) id / 255, 1.5, -1, 0.2 });
      case 1;  ImageWrite(IMAGE_R8G8B8A8_UNORM, Texel(id, 1), ImageRead(IMAGE_R8G8B8A8_UNORM, Texel(LAST - id, 0)));
      case 2;
         texel := ImageRead(IMAGE_R8G8B8A8_UNORM, Texel(id, 1)) * 255;
         ExpectAll(data, all(abs(texel - f32x4.{ cast(f32) (LAST - id), 255, 0, 51 }) < 0.01));
   }
} @imagetest

// a format with one component: the others are not stored, y and z are read as 0 and w as 1. ImageRead* and ImageWrite see the same texels as the atomics
Images_OneComponent :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;
         ImageWrite(IMAGE_R32_SFLOAT, Texel(id, 0), Float(id));
         ImageWrite(IMAGE_R32_SINT,   Texel(id, 0), Int(id) - 5);
         ImageAtomicStore(IMAGE_R32_UINT, Texel(id, 0), cast(u32) id + 7);

      case 2;
         right := all(ImageRead(IMAGE_R32_SFLOAT, Texel(id, 0)) == f32x4.{ Float(id).x, 0, 0, 1 });
         right &&= ImageAtomicLoads32(IMAGE_R32_SINT, Texel(id, 0)) == id - 5;
         right &&= all(ImageReads32(IMAGE_R32_SINT, Texel(id, 0)) == s32x4.{ id - 5, 0, 0, 1 });
         right &&= all(ImageReadu32(IMAGE_R32_UINT, Texel(id, 0)) == u32x4.{ cast(u32) id + 7, 0, 0, 1 });
         ExpectAll(data, right);
   }
} @imagetest

//
// ImageDrefGather. every invocation gathers 4 other texels, with references between all the depths
//

#scope_file

// the texel with the smallest x and y of the 4 texels that an invocation gathers
GatherTexel :: (invocation: s32) -> s32x2 { return s32x2.{ invocation % 8 * 7 + 3, invocation / 8 * 6 + 2 }; }

// the corner that the 4 texels share
GatherUv :: (texel: s32x2) -> f32x2 { return spirvIntrinsics.vectorcast(f32x2, texel + 1) / IMAGE_SIZE; }

// the order of the 4 texels is what vulkan says: (0, 1), (1, 1), (1, 0), (0, 0)
ExpectedGather :: (texel: s32x2, layer: s32, reference: f32) -> f32x4 {
   Lit :: (reference: f32, depth: f32) -> f32 { return ifx reference < depth then cast(f32) 1 else 0; }
   return f32x4.{
      Lit(reference, TestDepth(texel.x,     texel.y + 1, layer)),
      Lit(reference, TestDepth(texel.x + 1, texel.y + 1, layer)),
      Lit(reference, TestDepth(texel.x + 1, texel.y,     layer)),
      Lit(reference, TestDepth(texel.x,     texel.y,     layer)),
   };
}

Reference :: (i: s32) -> f32 { return (cast(f32) i + 0.5) / 16; }

// the direction to a place on a face of a cube, the inverse of the table in the vulkan spec (cube map face selection)
CubeDirection :: (face: s32, uv: f32x2) -> f32x3 {
   a := uv.x * 2 - 1;
   b := uv.y * 2 - 1;
   if face == {
      case 0; return f32x3.{  1, -b, -a };
      case 1; return f32x3.{ -1, -b,  a };
      case 2; return f32x3.{  a,  1,  b };
      case 3; return f32x3.{  a, -1, -b };
      case 4; return f32x3.{  a, -b,  1 };
   }
   return f32x3.{ -a, -b, -1 };
}

#scope_export

Images_DrefGather :: (data: *ImageTestData) {
   using spirvIntrinsics;
   if (data.stage != 2) return;

   texel := GatherTexel(xx localinvocationindex);
   right := true;
   for i: 0..15  if (any(ImageDrefGather(images[IMAGE_DEPTH], samplers[SAMPLER_DEPTH_LESS], GatherUv(texel), Reference(xx i)) != ExpectedGather(texel, 0, Reference(xx i))))  right = false;
   ExpectAll(data, right);

   // the depths are 8, 13, 10, 5 (/ 16). by the indices in the heaps
   if (localinvocationindex != 0) return;
   lit := ImageDrefGather(IMAGE_DEPTH, SAMPLER_DEPTH_LESS, GatherUv(texel), 9.5 / 16);
   Expect(data, lit.x.(s64), 0);
   Expect(data, lit.y.(s64), 1);
   Expect(data, lit.z.(s64), 1);
   Expect(data, lit.w.(s64), 0);
} @imagetest

Images_DrefGatherArray :: (data: *ImageTestData) {
   using spirvIntrinsics;
   if (data.stage != 2) return;

   texel := GatherTexel(xx localinvocationindex);
   right := true;
   for layer: 0..5 {
      for i: 0..15  if (any(ImageDrefGatherArray(images[IMAGE_DEPTH_ARRAY], samplers[SAMPLER_DEPTH_LESS], GatherUv(texel), xx layer, Reference(xx i)) != ExpectedGather(texel, xx layer, Reference(xx i))))  right = false;
   }
   ExpectAll(data, right);
} @imagetest

// the functions with an offset give what the ones without it give at the texel that is offset away
Images_DrefOffsets :: (data: *ImageTestData) {
   using spirvIntrinsics;
   if (data.stage != 2) return;
   OFFSET :: s32x2.{ -2, 5 };

   texel := GatherTexel(xx localinvocationindex);
   moved := texel + OFFSET;
   uv    := (vectorcast(f32x2, texel) + 0.5) / IMAGE_SIZE;
   right := true;
   for i: 0..15 {
      reference := Reference(xx i);
      if (any(ImageDrefGatherOffset(images[IMAGE_DEPTH], samplers[SAMPLER_DEPTH_LESS], GatherUv(texel), reference, OFFSET) != ExpectedGather(moved, 0, reference)))  right = false;
      if (any(ImageDrefGatherOffset(IMAGE_DEPTH, SAMPLER_DEPTH_LESS, GatherUv(texel), reference, .{ -2, 5 }) != ExpectedGather(moved, 0, reference)))  right = false;
      if (ImageSampleDrefLodOffset(images[IMAGE_DEPTH], samplers[SAMPLER_DEPTH_LESS], uv, reference, 0, OFFSET) != ExpectedGather(moved, 0, reference).w)  right = false;

      for layer: 0..5 {
         if (any(ImageDrefGatherOffsetArray(images[IMAGE_DEPTH_ARRAY], samplers[SAMPLER_DEPTH_LESS], GatherUv(texel), xx layer, reference, OFFSET) != ExpectedGather(moved, xx layer, reference)))  right = false;
         if (ImageSampleDrefLodOffsetArray(IMAGE_DEPTH_ARRAY, SAMPLER_DEPTH_LESS, uv, xx layer, reference, 0, .{ -2, 5 }) != ExpectedGather(moved, xx layer, reference).w)  right = false;
      }
   }

   // the depths themselves
   depths := ImageGatherOffset(images[IMAGE_DEPTH], samplers[SAMPLER_NEAREST], GatherUv(texel), 0, OFFSET);
   right &&= all(depths == f32x4.{ TestDepth(moved.x, moved.y + 1, 0), TestDepth(moved.x + 1, moved.y + 1, 0), TestDepth(moved.x + 1, moved.y, 0), TestDepth(moved.x, moved.y, 0) });
   right &&= ImageSampleLodOffset(IMAGE_DEPTH, SAMPLER_NEAREST, uv, 0, .{ -2, 5 }).x == TestDepth(moved.x, moved.y, 0);
   ExpectAll(data, right);
} @imagetest

// ImageFetch, ImageSampleLod and ImageGather of integer images. the values dont fit in a f32, and the u32 ones dont fit in a s32
Images_SampledIntegers :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;
   OFFSET :: s32x2.{ -2, 5 };

   if data.stage == {
      case 0;
         ImageWrite(images[IMAGE_R32G32B32A32_SINT], Texel(id, 0), Int(id));
         ImageWrite(images[IMAGE_R32G32B32A32_UINT], Texel(id, 0), Uint(id));

      case 2;
         // the invocation that wrote the first of the 4 texels. the ones on its right and below are of invocations too
         first := min(id % 8, 6) + min(id / 8, 6) * 8;
         texel := Texel(first, 0);
         uv    := (vectorcast(f32x2, Texel(id, 0)) + 0.5) / IMAGE_SIZE;
         moved := (vectorcast(f32x2, Texel(id, 0) - OFFSET) + 0.5) / IMAGE_SIZE;
         right := true;
         right &&= all(ImageFetchs32(images[IMAGE_SINT_SAMPLED], Texel(id, 0), 0) == Int(id));
         right &&= all(ImageFetchs32(IMAGE_SINT_SAMPLED, Texel(id, 0), 0) == Int(id));
         right &&= all(ImageSampleLods32(images[IMAGE_SINT_SAMPLED], samplers[SAMPLER_NEAREST], uv, 0) == Int(id));
         right &&= all(ImageSampleLods32(IMAGE_SINT_SAMPLED, SAMPLER_NEAREST, uv, 0) == Int(id));
         right &&= all(ImageSampleLodOffsets32(images[IMAGE_SINT_SAMPLED], samplers[SAMPLER_NEAREST], moved, 0, OFFSET) == Int(id));
         right &&= all(ImageGathers32(images[IMAGE_SINT_SAMPLED], samplers[SAMPLER_NEAREST], GatherUv(texel), 1) == s32x4.{ Int(first + 8).y, Int(first + 9).y, Int(first + 1).y, Int(first).y });
         right &&= all(ImageGathers32(IMAGE_SINT_SAMPLED, SAMPLER_NEAREST, GatherUv(texel), 2) == s32x4.{ Int(first + 8).z, Int(first + 9).z, Int(first + 1).z, Int(first).z });
         right &&= all(ImageGatherOffsets32(images[IMAGE_SINT_SAMPLED], samplers[SAMPLER_NEAREST], GatherUv(texel - OFFSET), 0, OFFSET) == s32x4.{ Int(first + 8).x, Int(first + 9).x, Int(first + 1).x, Int(first).x });
         right &&= all(ImageFetchu32(images[IMAGE_UINT_SAMPLED], Texel(id, 0), 0) == Uint(id));
         right &&= all(ImageFetchu32(IMAGE_UINT_SAMPLED, Texel(id, 0), 0) == Uint(id));
         right &&= all(ImageSampleLodu32(images[IMAGE_UINT_SAMPLED], samplers[SAMPLER_NEAREST], uv, 0) == Uint(id));
         right &&= all(ImageSampleLodu32(IMAGE_UINT_SAMPLED, SAMPLER_NEAREST, uv, 0) == Uint(id));
         right &&= all(ImageSampleLodOffsetu32(images[IMAGE_UINT_SAMPLED], samplers[SAMPLER_NEAREST], moved, 0, OFFSET) == Uint(id));
         right &&= all(ImageGatheru32(images[IMAGE_UINT_SAMPLED], samplers[SAMPLER_NEAREST], GatherUv(texel), 1) == u32x4.{ Uint(first + 8).y, Uint(first + 9).y, Uint(first + 1).y, Uint(first).y });
         right &&= all(ImageGatheru32(IMAGE_UINT_SAMPLED, SAMPLER_NEAREST, GatherUv(texel), 2) == u32x4.{ Uint(first + 8).z, Uint(first + 9).z, Uint(first + 1).z, Uint(first).z });
         right &&= all(ImageGatherOffsetu32(images[IMAGE_UINT_SAMPLED], samplers[SAMPLER_NEAREST], GatherUv(texel - OFFSET), 0, OFFSET) == u32x4.{ Uint(first + 8).x, Uint(first + 9).x, Uint(first + 1).x, Uint(first).x });
         ExpectAll(data, right);
   }
} @imagetest

// the offset has to be a constant
Images_VariableOffset :: (data: *ImageTestData) {
   using spirvIntrinsics;
   offset := s32x2.{ data.stage, 0 };
   data.got[0] = cast(s64) ImageSampleLodOffset(images[IMAGE_DEPTH], samplers[SAMPLER_NEAREST], f32x2.{ 0.5, 0.5 }, 0, offset).x;
} @compileerror @"the offset of ImageSampleLodOffset must be a constant"

// a sampler cant be stored in a variable, its index can
Images_SamplerInVariable :: (data: *ImageTestData) {
   using spirvIntrinsics;
   s := samplers[SAMPLER_NEAREST];
   data.got[0] = cast(s64) ImageSampleLod(images[IMAGE_DEPTH], s, f32x2.{ 0.5, 0.5 }, 0).x;
} @compileerror @"samplers can only be used as the sampler argument of an image function"

// the heaps have no count
Images_LoopOverHeap :: (data: *ImageTestData) {
   using spirvIntrinsics;
   for sampler, i: samplers  if (i == 1) break;
} @compileerror @"samplers can only be indexed"

Images_HeapCount :: (data: *ImageTestData) {
   data.got[0] = spirvIntrinsics.images.count;
} @compileerror @"images can only be indexed"

Images_DrefGatherCube :: (data: *ImageTestData) {
   using spirvIntrinsics;
   if (data.stage != 2) return;

   texel := GatherTexel(xx localinvocationindex);
   right := true;
   for face: 0..5 {
      direction := CubeDirection(xx face, GatherUv(texel));
      for i: 0..15  if (any(ImageDrefGatherCube(images[IMAGE_DEPTH_CUBE], samplers[SAMPLER_DEPTH_LESS], direction, Reference(xx i)) != ExpectedGather(texel, xx face, Reference(xx i))))  right = false;
   }
   ExpectAll(data, right);
} @imagetest

// two cubes, the layers 6 to 11 are the faces of the second one
Images_CubeArray :: (data: *ImageTestData) {
   using spirvIntrinsics;
   if (data.stage != 2) return;

   texel := GatherTexel(xx localinvocationindex);
   right := true;
   for cube: 0..1  for face: 0..5 {
      layer := cast(s32) (cube * 6 + face);
      direction := CubeDirection(xx face, GatherUv(texel));
      for i: 0..15  if (any(ImageDrefGatherCubeArray(images[IMAGE_DEPTH_CUBE_ARRAY], samplers[SAMPLER_DEPTH_LESS], direction, xx cube, Reference(xx i)) != ExpectedGather(texel, layer, Reference(xx i))))  right = false;

      // the middle of the texel
      depth  := TestDepth(texel.x, texel.y, layer);
      center := CubeDirection(xx face, (vectorcast(f32x2, texel) + 0.5) / IMAGE_SIZE);
      if (ImageSampleLodCubeArray(images[IMAGE_DEPTH_CUBE_ARRAY], samplers[SAMPLER_NEAREST], center, xx cube, 0).x != depth)  right = false;
      if (ImageSampleDrefLodCubeArray(IMAGE_DEPTH_CUBE_ARRAY, SAMPLER_DEPTH_LESS, center, xx cube, depth - 0.01, 0) != 1)  right = false;
      if (ImageSampleDrefLodCubeArray(IMAGE_DEPTH_CUBE_ARRAY, SAMPLER_DEPTH_LESS, center, xx cube, depth + 0.01, 0) != 0)  right = false;
   }
   ExpectAll(data, right);

   if (localinvocationindex != 0) return;
   size := ImageQuerySizeLodCubeArray(images[IMAGE_DEPTH_CUBE_ARRAY], 0);
   Expect(data, size.x, IMAGE_SIZE);
   Expect(data, size.y, IMAGE_SIZE);
   Expect(data, size.z, 2);
   Expect(data, ImageQueryLevelsCubeArray(images[IMAGE_DEPTH_CUBE_ARRAY]), 1);
} @imagetest

Images_QueryLodInCompute :: (data: *ImageTestData) {
   using spirvIntrinsics;
   lod := ImageQueryLod(images[0], samplers[0], .{ 0.5, 0.5 });
   data.count = cast(s32) lod.x;
} @compileerror @"ImageQueryLod only exists in fragment shaders"

// what an invocation wrote to an image and to a buffer before the barrier is what another one reads after it
Images_WorkgroupBarrier :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id    := cast(s32) localinvocationindex;
   other := LAST - id;

   if data.stage == {
      case 1;
         ImageWrite(images[IMAGE_R32G32B32A32_SINT], Texel(id, 0), Int(id));
         data.seen[id] = cast(u32) id + 100;
         WorkgroupBarrier();

         right := all(ImageReads32(images[IMAGE_R32G32B32A32_SINT], Texel(other, 0)) == Int(other)) && data.seen[other] == cast(u32) other + 100;
         WorkgroupBarrier();
         data.seen[id] = 0;
         if (right)  data.seen[id] = 1;

      case 2;
         ExpectAll(data, data.seen[id] == 1);
   }
} @imagetest
