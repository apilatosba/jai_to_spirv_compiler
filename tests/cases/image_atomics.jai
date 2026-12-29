// the atomics on storage images (IMAGE_ATOMICS). all the invocations use the same texels

// texel 0 to 11 are one atomic each. one is 1, its type is the type of the image
ImageAtomics :: (data: *ImageTestData, image: u32, one: $T) {
   using spirvIntrinsics;
   id   := localinvocationindex;
   x    := one * cast(T) id;
   zero := cast(T) 0;
   bit  := one << cast(T) (id % 31);
   high := one << cast(T) (size_of(T) * 8 - 2); // it doesnt fit in 32 bits if the image is 64 bit

   if data.stage == {
      case 0;
         texel := cast(s32) id;
         if (texel > 11) return;
         value := zero;
         if (texel == 1) value = 1000;
         if (texel == 3) value = ~zero;
         ImageAtomicStore(image, s32x2.{ texel, 0 }, value);

      case 1;
         // every invocation gets a different old value, only if the add is atomic
         old := ImageAtomicAdd(image, .{ 0, 0 }, one);
         AtomicAdd(*data.seen[cast(s32) old % IMAGE_TEST_INVOCATIONS], (1).(u32));

         ImageAtomicMin(image, .{ 1, 0 }, x + 7);
         ImageAtomicMax(image, .{ 2, 0 }, x + 7);
         ImageAtomicAnd(image, .{ 3, 0 }, ~bit);
         ImageAtomicOr(image,  .{ 4, 0 }, bit);
         ImageAtomicXor(image, .{ 5, 0 }, x);

         // one invocation wins, it writes the same value to the next texel
         if (ImageAtomicCompareExchange(image, .{ 6, 0 }, zero, x + 1) == zero)  ImageAtomicStore(image, .{ 7, 0 }, x + 1);

         // what is exchanged out is added to the next texel, so nothing is lost: the sum is in the two texels
         ImageAtomicAdd(image, .{ 9, 0 }, ImageAtomicExchange(image, .{ 8, 0 }, x + 1));

         // signed and unsigned are different here
         if (id == 5)  ImageAtomicMin(image, .{ 10, 0 }, zero - 3);

         if (id == 6)  ImageAtomicAdd(image, .{ 11, 0 }, high, .AcquireRelease);

      case 2;
         if (id != 0) return;

         r: [12] T;
         for texel: 0..11 {
            #if T == s32  r[texel] = ImageAtomicLoads32(image, s32x2.{ xx texel, 0 });
            #if T == u32  r[texel] = ImageAtomicLoadu32(image, s32x2.{ xx texel, 0 });
            #if T == s64  r[texel] = ImageAtomicLoads64(image, s32x2.{ xx texel, 0 });
            #if T == u64  r[texel] = ImageAtomicLoadu64(image, s32x2.{ xx texel, 0 });
         }

         once := 0;
         for data.seen  if (it == 1) once += 1;
         Expect(data, once, IMAGE_TEST_INVOCATIONS);

         allBits := (one << 31) - 1; // of the 31 different values of bit
         #if size_of(T) == 4  allBits = ~(one << 31);

         Expect(data, r[0].(s64), 64);
         Expect(data, r[1].(s64), 7);
         Expect(data, r[2].(s64), 70);
         Expect(data, r[3] == ~allBits, true);
         Expect(data, r[4] == allBits, true);
         Expect(data, r[5].(s64), 0);
         Expect(data, r[6] == r[7], true);
         Expect(data, r[6] >= 1 && r[6] <= 64, true);
         Expect(data, (r[8] + r[9]).(s64), 64 * 65 / 2);
         Expect(data, r[10] == ifx zero - 1 < zero then zero - 3 else zero, true);
         Expect(data, r[11] == high, true);
   }
}

ImageAtomics_s32 :: (data: *ImageTestData) { ImageAtomics(data, IMAGE_R32_SINT, (1).(s32)); } @imagetest
ImageAtomics_u32 :: (data: *ImageTestData) { ImageAtomics(data, IMAGE_R32_UINT, (1).(u32)); } @imagetest
ImageAtomics_s64 :: (data: *ImageTestData) { ImageAtomics(data, IMAGE_R64_SINT, (1).(s64)); } @imagetest
ImageAtomics_u64 :: (data: *ImageTestData) { ImageAtomics(data, IMAGE_R64_UINT, (1).(u64)); } @imagetest

// load, store and exchange, by the heap this time
ImageAtomics_f32 :: (data: *ImageTestData) {
   using spirvIntrinsics;
   x := cast(f32) localinvocationindex;
   coordinate := s32x2.{ xx localinvocationindex, 1 };

   if data.stage == {
      case 0;
         ImageAtomicStore(images[IMAGE_R32_SFLOAT], coordinate, x * 0.5);

      case 1;
         old := ImageAtomicExchange(images[IMAGE_R32_SFLOAT], coordinate, x - 100.25);
         if (old == x * 0.5)  data.seen[localinvocationindex] = 1;

      case 2;
         if (ImageAtomicLoad(images[IMAGE_R32_SFLOAT], coordinate) == x - 100.25)  AtomicAdd(*data.seen[localinvocationindex], (1).(u32));
         WorkgroupBarrier();
         if (localinvocationindex != 0) return;
         for data.seen  Expect(data, it, 2);
   }
} @imagetest

// skipped if the driver doesnt have them, see SkipImageTest
ImageAtomics_FloatAddMinMax :: (data: *ImageTestData) {
   using spirvIntrinsics;
   x := cast(f32) localinvocationindex + 1;

   if data.stage == {
      case 0;
         if (localinvocationindex < 3)  ImageAtomicStore(images[IMAGE_R32_SFLOAT], s32x2.{ xx localinvocationindex, 0 }, 0.0);

      case 1;
         ImageAtomicAdd(images[IMAGE_R32_SFLOAT], .{ 0, 0 }, x);
         ImageAtomicMin(images[IMAGE_R32_SFLOAT], .{ 1, 0 }, x - 10);
         ImageAtomicMax(images[IMAGE_R32_SFLOAT], .{ 2, 0 }, x * 0.5);

      case 2;
         if (localinvocationindex != 0) return;
         Expect(data, ImageAtomicLoad(images[IMAGE_R32_SFLOAT], .{ 0, 0 }).(s64), 64 * 65 / 2);
         Expect(data, ImageAtomicLoad(images[IMAGE_R32_SFLOAT], .{ 1, 0 }).(s64), -9);
         Expect(data, ImageAtomicLoad(images[IMAGE_R32_SFLOAT], .{ 2, 0 }).(s64), 32);
   }
} @imagetest

ImageAtomics_LoadRelease :: (data: *ImageTestData) {
   using spirvIntrinsics;
   data.count = ImageAtomicLoads32(images[IMAGE_R32_SINT], .{ 0, 0 }, .Release);
} @compileerror @"ImageAtomicLoads32 cant be Release (a load cant release)"

ImageAtomics_StoreAcquire :: (data: *ImageTestData) {
   using spirvIntrinsics;
   ImageAtomicStore(images[IMAGE_R32_SINT], .{ 0, 0 }, data.count, .Acquire);
} @compileerror @"ImageAtomicStore cant be Acquire (a store cant acquire)"

ImageAtomics_SemanticsNotConstant :: (data: *ImageTestData) {
   using spirvIntrinsics;
   semantics := ifx data.stage == 0 then MemorySemantics.Acquire else .Relaxed;
   data.count = ImageAtomicAdd(images[IMAGE_R32_SINT], .{ 0, 0 }, data.count, semantics);
} @compileerror @"the semantics of ImageAtomicAdd has to be a constant"
