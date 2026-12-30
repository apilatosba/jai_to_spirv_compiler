//
// what a case gets: a pointer to this. the runner fills it with the same bytes for the cpu and the gpu, only the pointers are different (each side gets the addresses of its own memory).
// everything but the pointers is compared after the case ran, so a case can also write to the inputs.
//
TestPair :: struct {
   a: s32;
   b: f32;
}

TestData :: struct {
   // the inputs. they are only known at runtime, so nothing is folded away
   i:       [16] s32;      // 0, 1, 2, ... 15
   n:       [16] s32;      // 0, -1, -2, ... -15
   u:       [16] u32;
   l:       [8] s64;
   f:       [16] f32;      // 0, 0.5, 1.0...
   d:       [8] f64;
   b8:      [8] s8;        // -4, -3, ... 3
   ub8:     [8] u8;        // 252, ... 255, 0, ...
   w16:     [8] s16;
   uw16:    [8] u16;
   big:     s32;           // S32_MAX
   small:   s32;           // S32_MIN
   ubig:    u32;           // U32_MAX
   ulbig:   u64;           // U64_MAX
   yes:     bool;
   no:      bool;

   // the outputs, in the order they were written (Out)
   count:   s32;
   fcount:  s32;
   out:     [256] s64;
   fout:    [128] f64;     // these are compared with a tolerance

   ints:    *s32;          // 64 of them: 100, 101, ...
   pairs:   *TestPair;     // 16 of them: { 0, 0.25 }, { 10, 0.5 }...
   memory:  *u8;           // 1024 bytes, zero
   self:    *TestData;
}

INT_COUNT      :: 64;
PAIR_COUNT     :: 16;
MEMORY_SIZE    :: 1024;

Out :: (data: *TestData, x: s64)  { data.out[data.count] = x; data.count += 1; }
Out :: (data: *TestData, x: u64)  { data.out[data.count] = cast,no_check(s64) x; data.count += 1; }
Out :: (data: *TestData, x: s32)  { data.out[data.count] = x; data.count += 1; }
Out :: (data: *TestData, x: u32)  { data.out[data.count] = x; data.count += 1; }
Out :: (data: *TestData, x: bool) { data.out[data.count] = ifx x then 1 else 0; data.count += 1; }
OutF :: (data: *TestData, x: f32) { data.fout[data.fcount] = x; data.fcount += 1; }
OutD :: (data: *TestData, x: f64) { data.fout[data.fcount] = x; data.fcount += 1; }

//
// what an @imagetest case gets. the images only exist on the gpu, so the case says what is right itself (Expect).
// IMAGE_TEST_INVOCATIONS invocations run in one workgroup, and the case runs three times (stage is 0, 1, 2) with the images and this data kept between them.
// so a case can write the images in stage 0, do what it tests in stage 1, and check in stage 2.
//
ImageTestData :: struct {
   stage:   s32;
   count:   s32;        // of got and want
   got:     [128] s64;
   want:    [128] s64;
   seen:    [IMAGE_TEST_INVOCATIONS] u32; // zero before stage 0
}

IMAGE_TEST_INVOCATIONS :: 64;

// the indices of the images in the heap. they are 2D storage images of IMAGE_SIZE x IMAGE_SIZE. the order is the order of IMAGE_FORMATS in gpu.jai
IMAGE_R32_SINT:            u32 : 0;
IMAGE_R32_UINT:            u32 : 1;
IMAGE_R64_SINT:            u32 : 2;
IMAGE_R64_UINT:            u32 : 3;
IMAGE_R32_SFLOAT:          u32 : 4;
IMAGE_R32G32B32A32_SFLOAT: u32 : 5;
IMAGE_R32G32B32A32_SINT:   u32 : 6;
IMAGE_R32G32B32A32_UINT:   u32 : 7;
IMAGE_R8G8B8A8_UNORM:      u32 : 8;

// the depth image as 2D (layer 0), 2D array, cube (both the first 6 layers) and array of 2 cubes. it is a sampled image of 12 layers, TestDepth is what is in it. the order is the order of DEPTH_VIEWS in gpu.jai
IMAGE_DEPTH:               u32 : 9;
IMAGE_DEPTH_ARRAY:         u32 : 10;
IMAGE_DEPTH_CUBE:          u32 : 11;
IMAGE_DEPTH_CUBE_ARRAY:    u32 : 12;

// the images that are not 2D: 1D with 100 texels, 3D with 32 x 16 x 8, and 2D array with 32 x 16 and 5 layers. the order is the order of KIND_IMAGES in gpu.jai.
// the SAMPLED ones are the same images as the R32G32B32A32_SFLOAT ones, as sampled images
IMAGE_1D_R32_SINT:         u32 : 13;
IMAGE_1D_FLOAT:            u32 : 14;
IMAGE_1D_SAMPLED:          u32 : 15;
IMAGE_3D_R32_SINT:         u32 : 16;
IMAGE_3D_FLOAT:            u32 : 17;
IMAGE_3D_SAMPLED:          u32 : 18;
IMAGE_ARRAY_R32_SINT:      u32 : 19;
IMAGE_ARRAY_FLOAT:         u32 : 20;
IMAGE_ARRAY_SAMPLED:       u32 : 21;

// the images of IMAGE_R32G32B32A32_SINT and IMAGE_R32G32B32A32_UINT, as sampled images. the order is the order of SAMPLED_FORMATS in gpu.jai
IMAGE_SINT_SAMPLED:        u32 : 22;
IMAGE_UINT_SAMPLED:        u32 : 23;

// the indices of the samplers in their heap. the result of the compare is 1 if reference < depth. both are nearest and clamp
SAMPLER_DEPTH_LESS:        u32 : 0;
SAMPLER_NEAREST:           u32 : 1;

IMAGE_SIZE :: 64;

// 0, 1/16, ... 15/16. the 4 texels of a gather are all different
TestDepth :: (x: s32, y: s32, layer: s32) -> f32 { return cast(f32) ((x * 5 + y * 3 + layer * 7) % 16) / 16; }

// not atomic, only one invocation can call these
Expect :: (data: *ImageTestData, got: s64, want: s64) {
   data.got[data.count]  = got;
   data.want[data.count] = want;
   data.count += 1;
}
Expect :: (data: *ImageTestData, got: bool, want: bool) { Expect(data, ifx got then 1 else 0, ifx want then 1 else 0); }
