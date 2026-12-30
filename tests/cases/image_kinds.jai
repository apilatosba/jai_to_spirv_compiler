//
// the images that are not 2D: ImageRead, ImageWrite and the atomics (the coordinate decides if the image is 1D, 2D or 3D, the array ones have their own names), and the size.
// stage 0 writes a value to a texel for each invocation, stage 1 changes the texel of another invocation, stage 2 checks it.
// the texels of the 64 invocations are 4 x 4 x 4, x, y and z (or the layer) are different.
//

#scope_file

LAST :: IMAGE_TEST_INVOCATIONS - 1;

Volume :: (invocation: s32) -> s32x3 { return s32x3.{ invocation % 4 + 20, invocation / 4 % 4 + 9, invocation / 16 + 1 }; }
Value  :: (invocation: s32) -> f32x4 { x := cast(f32) invocation; return f32x4.{ x + 0.25, -x, x * 8, 3 }; }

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

ImageKinds_1D :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(images[IMAGE_1D_FLOAT], id + 30, Value(id));
      case 1;  ImageWrite(IMAGE_1D_FLOAT, id + 30, ImageRead(IMAGE_1D_FLOAT, id + 30) * 2);
      case 2;
         want  := Value(LAST - id) * 2;
         texel := LAST - id + 30;
         right := all(ImageRead(images[IMAGE_1D_FLOAT], texel) == want);
         right &&= all(ImageFetch1D(images[IMAGE_1D_SAMPLED], texel, 0) == want);
         right &&= all(ImageSampleLod1D(images[IMAGE_1D_SAMPLED], samplers[SAMPLER_NEAREST], (cast(f32) texel + 0.5) / 100, 0) == want);
         ExpectAll(data, right);
         if (id != 0) return;
         Expect(data, ImageQuerySize1D(images[IMAGE_1D_FLOAT]), 100);
         Expect(data, ImageQuerySizeLod1D(images[IMAGE_1D_SAMPLED], 0), 100);
         Expect(data, ImageQueryLevels1D(images[IMAGE_1D_SAMPLED]), 1);
   }
} @imagetest

ImageKinds_3D :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  ImageWrite(images[IMAGE_3D_FLOAT], Volume(id), Value(id));
      case 1;  ImageWrite(IMAGE_3D_FLOAT, Volume(id), ImageRead(IMAGE_3D_FLOAT, Volume(id)) * 2);
      case 2;
         want  := Value(LAST - id) * 2;
         texel := Volume(LAST - id);
         right := all(ImageRead(images[IMAGE_3D_FLOAT], texel) == want);
         right &&= all(ImageFetch3D(images[IMAGE_3D_SAMPLED], texel, 0) == want);
         right &&= all(ImageSampleLod3D(images[IMAGE_3D_SAMPLED], samplers[SAMPLER_NEAREST], (vectorcast(f32x3, texel) + 0.5) / f32x3.{ 32, 16, 8 }, 0) == want);
         ExpectAll(data, right);
         if (id != 0) return;
         size := ImageQuerySize3D(images[IMAGE_3D_FLOAT]);
         Expect(data, size.x, 32);
         Expect(data, size.y, 16);
         Expect(data, size.z, 8);
   }
} @imagetest

ImageKinds_Array :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;  texel := Volume(id);  ImageWriteArray(images[IMAGE_ARRAY_FLOAT], texel.xy, texel.z, Value(id));
      case 1;  texel := Volume(id);  ImageWriteArray(IMAGE_ARRAY_FLOAT, texel.xy, texel.z, ImageReadArray(IMAGE_ARRAY_FLOAT, texel.xy, texel.z) * 2);
      case 2;
         want  := Value(LAST - id) * 2;
         texel := Volume(LAST - id);
         right := all(ImageReadArray(images[IMAGE_ARRAY_FLOAT], texel.xy, texel.z) == want);
         right &&= all(ImageFetchArray(images[IMAGE_ARRAY_SAMPLED], texel.xy, texel.z, 0) == want);
         right &&= all(ImageSampleLodArray(images[IMAGE_ARRAY_SAMPLED], samplers[SAMPLER_NEAREST], (vectorcast(f32x2, texel.xy) + 0.5) / f32x2.{ 32, 16 }, xx texel.z, 0) == want);
         ExpectAll(data, right);
         if (id != 0) return;
         size := ImageQuerySizeArray(images[IMAGE_ARRAY_FLOAT]);
         Expect(data, size.x, 32);
         Expect(data, size.y, 16);
         Expect(data, size.z, 5);
   }
} @imagetest

// the texel offsets. the offsets are different in each direction, and the wrong sign or order reads another invocation's texel (or one that is still 0).
// OFFSET is where the texel of the invocation is, seen from the texel that is sampled
ImageKinds_Offsets :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;
   OFFSET :: s32x3.{ -8, 7, 1 };

   if data.stage == {
      case 0;
         texel := Volume(id);
         ImageWrite(images[IMAGE_1D_FLOAT], id + 30, Value(id));
         ImageWrite(images[IMAGE_3D_FLOAT], texel, Value(id));
         ImageWriteArray(images[IMAGE_ARRAY_FLOAT], texel.xy, texel.z, Value(id));

      case 2;
         texel := Volume(id);
         right := all(ImageSampleLodOffset1D(images[IMAGE_1D_SAMPLED], samplers[SAMPLER_NEAREST], (cast(f32) (id + 30 + 5) + 0.5) / 100, 0, -5) == Value(id));
         right &&= all(ImageSampleLodOffset1D(IMAGE_1D_SAMPLED, SAMPLER_NEAREST, (cast(f32) (id + 30 - 7) + 0.5) / 100, 0, 7) == Value(id));

         uvw := (vectorcast(f32x3, texel - OFFSET) + 0.5) / f32x3.{ 32, 16, 8 };
         right &&= all(ImageSampleLodOffset3D(images[IMAGE_3D_SAMPLED], samplers[SAMPLER_NEAREST], uvw, 0, OFFSET) == Value(id));
         right &&= all(ImageSampleLodOffset3D(IMAGE_3D_SAMPLED, SAMPLER_NEAREST, uvw, 0, .{ -8, 7, 1 }) == Value(id));
         right &&= all(ImageSampleGradOffset3D(images[IMAGE_3D_SAMPLED], samplers[SAMPLER_NEAREST], uvw, .{}, .{}, OFFSET) == Value(id));

         // the layer doesnt move
         uv := (vectorcast(f32x2, texel.xy - s32x2.{ -8, 7 }) + 0.5) / f32x2.{ 32, 16 };
         right &&= all(ImageSampleLodOffsetArray(images[IMAGE_ARRAY_SAMPLED], samplers[SAMPLER_NEAREST], uv, xx texel.z, 0, .{ -8, 7 }) == Value(id));
         right &&= all(ImageSampleGradOffsetArray(IMAGE_ARRAY_SAMPLED, SAMPLER_NEAREST, uv, xx texel.z, .{}, .{}, .{ -8, 7 }) == Value(id));
         right &&= ImageGatherOffsetArray(images[IMAGE_ARRAY_SAMPLED], samplers[SAMPLER_NEAREST], uv + 0.5 / f32x2.{ 32, 16 }, xx texel.z, 0, .{ -8, 7 }).w == Value(id).x;
         ExpectAll(data, right);
   }
} @imagetest

// all the invocations add to one texel. its neighbor in z (or the next layer) has to keep its value.
// what one invocation exchanges in is seen by the integer read of the same image
ImageKinds_Atomics :: (data: *ImageTestData) {
   using spirvIntrinsics;
   id := cast(s32) localinvocationindex;

   if data.stage == {
      case 0;
         if (id != 0) return;
         for z: 0..4 {
            ImageAtomicStore(IMAGE_1D_R32_SINT, cast(s32) z, cast(s32) z * 1000);
            ImageAtomicStore(IMAGE_3D_R32_SINT, s32x3.{ 7, 5, xx z }, cast(s32) z * 1000);
            ImageAtomicStoreArray(IMAGE_ARRAY_R32_SINT, s32x2.{ 7, 5 }, cast(s32) z, cast(s32) z * 1000);
         }

      case 1;
         old := ImageAtomicAdd(images[IMAGE_1D_R32_SINT], 2, (1).(s32));
         AtomicAdd(*data.seen[old - 2000], (1).(u32)); // every invocation gets a different one
         ImageAtomicAdd(images[IMAGE_3D_R32_SINT], .{ 7, 5, 2 }, (1).(s32));
         ImageAtomicAddArray(images[IMAGE_ARRAY_R32_SINT], .{ 7, 5 }, 2, (1).(s32), .AcquireRelease);
         ImageAtomicMax(IMAGE_3D_R32_SINT, .{ 7, 5, 3 }, 3000 + id);
         if (ImageAtomicCompareExchangeArray(IMAGE_ARRAY_R32_SINT, .{ 7, 5 }, 3, (3000).(s32), 5000 + id) == 3000)  ImageAtomicExchangeArray(IMAGE_ARRAY_R32_SINT, .{ 7, 5 }, 4, 5000 + id);

      case 2;
         right := data.seen[id] == 1;
         WorkgroupBarrier();
         data.seen[id] = 0;
         ExpectAll(data, right);
         if (id != 0) return;
         for z: 1..2 {
            Expect(data, ImageAtomicLoads32(images[IMAGE_1D_R32_SINT], cast(s32) z), ifx z == 2 then 2064 else 1000);
            Expect(data, ImageAtomicLoads32(images[IMAGE_3D_R32_SINT], s32x3.{ 7, 5, xx z }), ifx z == 2 then 2064 else 1000);
            Expect(data, ImageAtomicLoadArrays32(images[IMAGE_ARRAY_R32_SINT], s32x2.{ 7, 5 }, xx z), ifx z == 2 then 2064 else 1000);
         }
         Expect(data, ImageReads32(images[IMAGE_1D_R32_SINT], 3).x, 3000);
         Expect(data, ImageReads32(images[IMAGE_3D_R32_SINT], .{ 7, 5, 3 }).x, 3063);
         winner := ImageReadArrays32(images[IMAGE_ARRAY_R32_SINT], .{ 7, 5 }, 3).x;
         Expect(data, winner >= 5000 && winner <= 5063, true);
         Expect(data, ImageReadArrays32(images[IMAGE_ARRAY_R32_SINT], .{ 7, 5 }, 4).x, winner);
   }
} @imagetest
