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
   Barrier();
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
