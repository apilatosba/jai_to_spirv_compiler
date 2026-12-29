#import "Basic";
#import "String";
#import "File";
#import "Math";
#import "ApilaSpirv";
Gpu :: #import,file "gpu.jai"; // its own module, so the names of vulkan and POSIX dont clash with the names of the cases

#load "data.jai";
#load "cases.jai";

Case :: struct {
   name:       string;
   procedure:  (data: *TestData);
}

#placeholder CASES;       // from run.jai
#placeholder IMAGE_CASES;

// everything a case can touch, in one allocation
Block :: struct {
   data:    TestData;
   ints:    [INT_COUNT] s32;
   pairs:   [PAIR_COUNT] TestPair;
   memory:  [MEMORY_SIZE] u8 #align 16;
}

Fill :: (block: *Block, address: u64) {
   memset(block, 0, size_of(Block));
   using block.data;
   for * i     it.* = xx it_index;
   for * n     it.* = xx -it_index;
   for * u     it.* = xx it_index;
   for * l     it.* = it_index - 4;
   for * f     it.* = 0.5 * it_index;
   for * d     it.* = 0.25 * it_index - 1;
   for * b8    it.* = xx (it_index - 4);
   for * ub8   it.* = cast,trunc(u8) (it_index - 4);
   for * w16   it.* = xx (it_index - 4);
   for * uw16  it.* = cast,trunc(u16) (it_index - 4);
   big = S32_MAX;
   small = S32_MIN;
   ubig = U32_MAX;
   ulbig = U64_MAX;
   yes = true;

   for * block.ints   it.* = xx (100 + it_index);
   for * block.pairs  it.* = .{ xx (it_index * 10), 0.25 * (it_index + 1) };

   data := *block.data;
   data.ints   = xx (address + cast(u64) (cast(*void) *block.ints - cast(*void) block));
   data.pairs  = xx (address + cast(u64) (cast(*void) *block.pairs - cast(*void) block));
   data.memory = xx (address + cast(u64) (cast(*void) *block.memory - cast(*void) block));
   data.self   = xx address;
}

ClearPointers :: (block: *Block) {
   block.data.ints   = null;
   block.data.pairs  = null;
   block.data.memory = null;
   block.data.self   = null;
}

FloatsMatch :: (a: float64, b: float64) -> bool {
   if (isnan(a) || isnan(b)) return isnan(a) && isnan(b);
   if (a == b) return true;
   scale: float64 = abs(a);
   if (abs(b) > scale) scale = abs(b);
   if (scale < 1) scale = 1;
   return abs(a - b) <= 0.0001 * scale;
}

// llvmpipe reads the memory of a loop even in the lanes that have already left it, so it crashes if the pointer is null by then (while p { ... p.* ... }).
// (LLVM 22.1.8. the spirv is fine, and so are the hardware drivers)
LLVMPIPE_CRASHES :: string.["WhileIf_D7"];

SkipImageTest :: (name: string) -> bool {
   if (name == "ImageAtomics_FloatAddMinMax")  return !Gpu.hasFloatImageAddMinMax;
   return false;
}

// a race doesnt have to happen the first time
IMAGE_TEST_REPEATS :: 20;

RunImageCases :: () -> failures: int {
   if (IMAGE_CASES.count == 0) return 0;

   depths: [..] f32;
   for layer: 0..11  for y: 0..IMAGE_SIZE - 1  for x: 0..IMAGE_SIZE - 1  array_add(*depths, TestDepth(xx x, xx y, xx layer));
   Gpu.CreateImages(depths);
   memory, gpuAddress := Gpu.AllocateGpuMemory(size_of(ImageTestData));
   data := cast(*ImageTestData) memory;

   failures := 0;
   skipped := 0;
   for name: IMAGE_CASES {
      if SkipImageTest(name) {
         print("skipped, the driver doesnt have the feature: %\n", name);
         skipped += 1;
         continue;
      }

      spirv, ok := read_entire_file(tprint("build/%.spv", name));
      assert(ok, "no spirv for %", name);

      failed := false;
      for 1..IMAGE_TEST_REPEATS {
         memset(data, 0, size_of(ImageTestData));
         for stage: 0..2 {
            data.stage = xx stage;
            if !Gpu.Run(spirv, gpuAddress) {
               print("FAIL %: the gpu didnt finish\n", name);
               exit(1); // the device is lost
            }
         }

         if data.count == 0 {
            print("FAIL %: it didnt check anything\n", name);
            failed = true;
         }
         for index: 0..data.count - 1 {
            if (data.got[index] == data.want[index]) continue;
            print("FAIL %: check %: got %, want %\n", name, index, data.got[index], data.want[index]);
            failed = true;
         }
         if (failed) break;
      }

      if (failed) failures += 1;
      reset_temporary_storage();
   }

   print("% image cases, % failed\n", IMAGE_CASES.count - skipped, failures);
   return failures;
}

main :: () {
   arguments := get_command_line_arguments();
   device := ifx arguments.count > 1 then parse_int(*arguments[1]) else 0;
   Gpu.InitializeGpu(xx device);

   memory, gpuAddress := Gpu.AllocateGpuMemory(size_of(Block));
   gpu := cast(*Block) memory;
   cpu := New(Block);

   failures := 0;
   skipped := 0;
   for CASES {
      if contains(Gpu.deviceName, "llvmpipe") && array_find(LLVMPIPE_CRASHES, it.name) {
         print("skipped on llvmpipe, it crashes the driver: %\n", it.name);
         skipped += 1;
         continue;
      }

      Fill(cpu, xx cpu);
      it.procedure(*cpu.data);

      spirv, ok := read_entire_file(tprint("build/%.spv", it.name));
      assert(ok, "no spirv for %", it.name);
      Fill(gpu, gpuAddress);
      if !Gpu.Run(spirv, gpuAddress) {
         print("FAIL %: the gpu didnt finish\n", it.name);
         exit(1); // the device is lost
      }

      ClearPointers(cpu);
      ClearPointers(gpu);

      failed := false;
      Mismatch :: (format: string, arguments: .. Any, caller := #scope_caller) #expand {
         if (!caller.failed) print("FAIL %\n", caller.it.name);
         caller.failed = true;
         print("     ");
         print(format, ..arguments);
         print("\n");
      }

      if (cpu.data.count != gpu.data.count)   Mismatch("% outputs on the cpu, % on the gpu", cpu.data.count, gpu.data.count);
      if (cpu.data.fcount != gpu.data.fcount) Mismatch("% float outputs on the cpu, % on the gpu", cpu.data.fcount, gpu.data.fcount);
      for index: 0..cpu.data.out.count - 1 {
         if (cpu.data.out[index] != gpu.data.out[index]) Mismatch("out[%]: cpu %, gpu %", index, cpu.data.out[index], gpu.data.out[index]);
      }
      for index: 0..cpu.data.fout.count - 1 {
         if (!FloatsMatch(cpu.data.fout[index], gpu.data.fout[index])) Mismatch("fout[%]: cpu %, gpu %", index, cpu.data.fout[index], gpu.data.fout[index]);
      }

      // the rest has to be the same bytes
      memset(*cpu.data.out, 0, size_of(type_of(cpu.data.out)));
      memset(*gpu.data.out, 0, size_of(type_of(gpu.data.out)));
      memset(*cpu.data.fout, 0, size_of(type_of(cpu.data.fout)));
      memset(*gpu.data.fout, 0, size_of(type_of(gpu.data.fout)));
      if !failed {
         a := cast(*u8) cpu;
         b := cast(*u8) gpu;
         for index: 0..size_of(Block) - 1 {
            if a[index] != b[index] {
               Mismatch("the memory is different at byte % of Block: cpu %, gpu %", index, a[index], b[index]);
               break;
            }
         }
      }

      if (cpu.data.count == 0 && cpu.data.fcount == 0) print("note: % has no outputs\n", it.name);
      if (failed) failures += 1;
      reset_temporary_storage();
   }

   print("% cases, % failed\n", CASES.count - skipped, failures);

   imageFailures := RunImageCases();
   if (failures || imageFailures) exit(1);
}
