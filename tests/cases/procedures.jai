// procedures, macros, defers, arrays

#scope_file

PF2 :: (x: s32) -> s32 { return x * 2; }
PFA :: PF2;
PFF :: (x: s32) -> s32 #foreign libc_ "abs";
libc_ :: #system_library "libc";
PCP :: (f: (s32) -> s32, x: s32) -> s32 { return f(x); }
PCPC :: ($f: (s32) -> s32, x: s32) -> s32 { return f(x); }
PS :: struct { f: (s32) -> s32; a: s32; }
PPM  :: struct { f: (s32) -> s32; k: s32; }
PPMP :: struct { f: (*s32) -> s32; k: s32; }
PPMV :: struct { f: () -> (); k: s32; }
PPMA :: struct { f: [2] (s32) -> s32; k: s32; }
PPMI :: struct { f: *(s32) -> s32; k: s32; }
PPMB :: struct { p: *PPM; k: s32; }
PCT :: (x: s32) -> s32 #compile_time { return 5; }
PVA :: (args: ..s32) -> s32 { return 1; }
PMO :: (x: $T) -> T #modify { T = s32; return true; } { return x * 2; }
PMU :: () -> s32 { return 4; }
PDF :: (x: s32, y := size_of(TestPair), loc := #caller_location) -> s64 { return x + y; }
PRV :: (x: s32) -> r: s32 { defer x_ := x; return x * 3; }
PCL :: (x: s32) #expand { `Out(`data, x); for 0..1 { if it == 1 break; `Out(`data, it); } }
PIT :: struct { n: s32; }
for_expansion :: (p: PIT, body: Code, flags: For_Flags) #expand { for i: 0..p.n - 1 { `it := i * 2; `it_index := i; #insert body; } }
PTE :: struct { kind: s32; union { a: s32; b: f32; } }
PNEST :: struct { using p: TestPair; q: struct { z: s32 = 4; }; arr: [2] struct { w: s32 = 6; }; }

#scope_export

Procedures_Q1 :: (data: *TestData) {
   f: (s32) -> s32 = PF2;
   Out(data, f(3));
} @compileerror @"f is a procedure pointer, there are no procedure pointers in spirv. only a "

Procedures_Q2 :: (data: *TestData) {
   Out(data, PFA(3));
} @gputest

Procedures_Q4 :: (data: *TestData) {
   Out(data, PCP(PF2, 3));
} @compileerror @"f is a procedure pointer, there are no procedure pointers in spirv. only a "

Procedures_Q5 :: (data: *TestData) {
   Out(data, PCPC(PF2, 3));
} @gputest

Procedures_Q6 :: (data: *TestData) {
   s: PS;
   s.f = PF2;
   Out(data, s.f(3));
} @compileerror @"f is a procedure pointer, there are no procedure pointers in spirv. only a "

Procedures_Q7 :: (data: *TestData) {
   Out(data, PVA(3));
} @compileerror @"a procedure with a variable number of arguments (..T) is not supported in a"

Procedures_Q8 :: (data: *TestData) {
   Out(data, PMO(data.i[3]));
   PMU();
} @gputest

Procedures_Q9 :: (data: *TestData) {
   Out(data, PDF(data.i[3]));
} @compileerror @"#location is not supported in a shader"

Procedures_Q10 :: (data: *TestData) {
   Out(data, PRV(data.i[3]));
   PCL(5);
} @gputest

Procedures_Q12 :: (data: *TestData) {
   s: PTE;
   s.a = 5;
   Out(data, s.a);
   s.b = 1.0;
   Out(data, s.a);
} @gputest

Procedures_Q13 :: (data: *TestData) {
   s: PNEST;
   Out(data, s.q.z);
   Out(data, s.arr[data.i[1]].w);
   s.a = 3;
   Out(data, s.p.a);
   t := s;
   t.arr[1].w = 9;
   Out(data, s.arr[1].w + t.arr[1].w);
} @gputest

Procedures_Q14 :: (data: *TestData) {
   x := data.i[3];
   {
      x := 5;
      Out(data, x);
   }
   Out(data, x);
   if x == 3 {
      y := x;
      x = 9;
      Out(data, y);
   }
   Out(data, x);
} @gputest

Procedures_Q15 :: (data: *TestData) {
   for x: 0..2 {
      defer Out(data, x + 100);
      if x == 1 continue;
      Out(data, x);
   }
   {
      defer Out(data, 7);
      defer Out(data, 8);
      if data.i[1] == 1 return;
   }
   Out(data, 1);
} @gputest

Procedures_Q16 :: (data: *TestData) {
   if data.i[3] == {
      case 1;
      Out(data, 1);
      case 3;
      if data.i[1] == 1 {
         Out(data, 4);
      }  else {
         Out(data, 5);
      }
      case 5;
      #through;
      case;
      Out(data, 9);
   }
   if data.f[2] == {
      case 1.0;
      Out(data, 11);
      case 2.0;
      Out(data, 12);
   }
} @gputest

Procedures_Q17 :: (data: *TestData) {
   while data.i[4] > 0 {
      data.i[4] -= 1;
      if data.i[4] == 2 continue;
      Out(data, data.i[4]);
      if data.i[4] == 1 break;
   }
} @gputest

Procedures_Q18 :: (data: *TestData) {
   a := data.i;
   a[2] = 77;
   Out(data, data.i[2]);
   b := a;
   b[2] += 1;
   Out(data, a[2]);
   data.i = b;
   Out(data, data.i[2]);
   m: [2][3] s32;
   m[data.i[1]][2] = 4;
   n := m[1];
   Out(data, n[2]);
   Out(data, m.count + n.count);
} @gputest

Procedures_Q19 :: (data: *TestData) {
   data.i[data.i[1]] <<= 3;
   data.i[2] ^= 7;
   data.u[3] >>= 1;
   data.f[3] /= 2;
   data.f[4] -= data.f[1];
   data.n[3] %= 2;
   data.n[4] >>= 1;
   data.b8[0] *= 100;
   data.w16[2] |= 0x7000;
   Out(data, 1);
} @gputest

Procedures_Q20 :: (data: *TestData) {
   p := data;
   q := p.self;
   Out(data, ifx q == null then 1 else 0);
   r := **data.pairs;
   Out(data, 2);
} @compileerror @"not an lvalue"

Procedures_Q22 :: (data: *TestData) {
   x := data.i[1];
   Out(data, min(x, 5));
   Out(data, max(x, 5));
   OutF(data, cast(f32) abs(data.n[4]));
   Out(data, abs(data.small));
} @compileerror @"this overload of abs of the Math module is not supported in a shader, only "


// the jai compiler doesnt tell the type of these untyped struct literals, see AssertStructLiteralHasType
#scope_file
PH :: struct { t: f32 = -1.0; a: s32; }
PRL :: (x: s32) -> PH { if x == 3 return .{}; h: PH; h.a = x; return h; }
PRLT :: (x: s32) -> PH { if x == 3 return PH.{}; h: PH; h.a = x; return h; }
PRA :: (x: s32) -> [2] PH { return .[.{}, .{}]; }
#scope_export

Procedures_ReturnUntypedLiteral :: (data: *TestData) {
   h := PRL(data.i[3]);
   OutF(data, h.t);
} @compileerror @"write the type of the literal instead: PH.{ ... }"

Procedures_ReturnTypedLiteral :: (data: *TestData) {
   h := PRLT(data.i[3]);
   OutF(data, h.t);
   Out(data, h.a);
} @gputest

Procedures_ReturnUntypedLiteralsInArray :: (data: *TestData) {
   h := PRA(3);
   OutF(data, h[1].t);
} @compileerror @"write the type of the literal instead: PH.{ ... }"

Procedures_AssignUntypedLiterals :: (data: *TestData) {
   a, b: PH;
   a, b = .{}, .{};
   OutF(data, a.t + b.t);
} @compileerror @"write the type of the literal instead: PH.{ ... }"

// there are no procedure pointers in spirv, a struct that has one is an error even if the shader doesnt use the member

Procedures_PointerMemberLocal :: (data: *TestData) {
   w: PPM;
   w.k = 3;
   Out(data, w.k);
} @compileerror @"PPM.f is a procedure pointer"

Procedures_PointerMemberBuffer :: (data: *TestData) {
   p := cast(*PPM) data.memory;
   p.k = 3;
   Out(data, p.k);
} @compileerror @"PPM.f is a procedure pointer"

Procedures_PointerMemberTakesPointer :: (data: *TestData) {
   w: PPMP;
   w.k = 3;
   Out(data, w.k);
} @compileerror @"PPMP.f is a procedure pointer"

// () -> () is also the type of the entry point
Procedures_PointerMemberNoArguments :: (data: *TestData) {
   w: PPMV;
   w.k = 3;
   Out(data, w.k);
} @compileerror @"PPMV.f is a procedure pointer"

Procedures_PointerMemberArray :: (data: *TestData) {
   p := cast(*PPMA) data.memory;
   p.k = 3;
   Out(data, p.k);
} @compileerror @"PPMA.f is a procedure pointer"

Procedures_PointerMemberIndirect :: (data: *TestData) {
   p := cast(*PPMI) data.memory;
   p.k = 3;
   Out(data, p.k);
} @compileerror @"PPMI.f is a procedure pointer"

// the struct is only reached through a pointer the shader doesnt follow
Procedures_PointerMemberBehindPointer :: (data: *TestData) {
   p := cast(*PPMB) data.memory;
   p.k = 3;
   Out(data, p.k);
} @compileerror @"PPM.f is a procedure pointer"

Procedures_PointerMemberRead :: (data: *TestData) {
   p := cast(*PPM) data.memory;
   Out(data, p.f == null);
} @compileerror @"there are no procedure pointers in spirv"

Procedures_PointerLocalArray :: (data: *TestData) {
   f: [2] (s32) -> s32;
   Out(data, 1);
} @compileerror @"there are no procedure pointers in spirv"
