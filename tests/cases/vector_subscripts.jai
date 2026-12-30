// v[i], a component of a vector with an index that is only known at runtime

#scope_file

BVector :: (data: *TestData, i: int) -> f32x4 { return f32x4.{ data.f[i], data.f[i + 1], data.f[i + 2], data.f[i + 3] }; }
BCounted :: (data: *TestData, i: s32) -> s32 { data.count += 1; data.out[data.count] = 1000 + i; return i; }
BValue :: (data: *TestData, v: f32x4, i: s32) { OutF(data, v[i]); OutF(data, v.yzw[i - 1]); OutF(data, v[2]); }
BStructValue :: (data: *TestData, s: BInner, i: s32) { OutF(data, s.color[i]); Out(data, s.flags[i]); OutF(data, s.color.zw[i - 2]); }
BPointer :: (v: *f32x4, i: s32) { v.*[i] = 50; v.*[0] += v.*[i]; }
BComponent :: (x: *f32) { x.* += 100; }

BInner :: struct { a: f32; color: f32x4; flags: bool4; }
BOuter :: struct { before: s32; inner: [3] BInner; using position: f32x3; m: mat4; }
BUnion :: struct { pad: s32; union { v: f32x4; u: [4] u32; } }

B_CONSTANT :: f32x4.{ 5, 6, 7, 8 };
B_INDEX :: 2;

#scope_export

VectorSubscripts_Read :: (data: *TestData) {
   using spirvIntrinsics;
   v := BVector(data, 3);
   for i: 0..3 {
      OutF(data, v[i]);
      OutF(data, BVector(data, i)[i]);
      OutF(data, B_CONSTANT[i]);
      OutF(data, (v * 2)[i]);
      BValue(data, v, 3);
   }
   for i: 0..1  { OutF(data, v.yz[i]); OutF(data, v.yzw.yz[i]); OutF(data, swizzle(v, "wx")[i]); }
   OutF(data, v[data.u[2]]);
   OutF(data, v[data.ub8[5]]);
   OutF(data, v[B_INDEX]);
   OutF(data, B_CONSTANT[B_INDEX]);
   OutF(data, v[1] + B_CONSTANT[3]);
} @gputest

VectorSubscripts_Write :: (data: *TestData) {
   v: f32x4;
   for i: 0..3  v[i] = data.f[i + 2];
   v[data.i[1]] += 10;
   v[data.i[2]] *= v[data.i[1]];
   v[3] = -1;
   v.yzw[data.i[1]] -= 0.5;
   v.yz[data.i[0]] = v.zw[data.i[1]];
   OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w);

   BPointer(*v, data.i[2]);
   BComponent(*v[data.i[1]]);
   OutF(data, v.x); OutF(data, v.y); OutF(data, v.z); OutF(data, v.w);
} @gputest

// a vector in a buffer, in arrays and structs, and a component of a matrix
VectorSubscripts_Nested :: (data: *TestData) {
   Do :: (data: *TestData, s: *BOuter) {
      i := data.i[2];
      s.inner[i].color = BVector(data, 1);
      s.inner[i].color[i] += 7;
      s.inner[1].color.xyz[i - 1] = 3;
      s.inner[i].flags[i] = data.yes;
      s.inner[i].flags[0] = !s.inner[i].flags[i];
      s.position[i] = 9;
      s.m[i][data.i[3]] = 21;
      s.m[1][i] = s.m[i][data.i[3]] + 1;
      BStructValue(data, s.inner[i], i);
      Out(data, s.inner[i].flags[0]);
      OutF(data, s.inner[1].color.y);
      OutF(data, s.z);
      OutF(data, s.m[2].w);
      OutF(data, s.m[1].z);
      OutF(data, s.m[1][i]);
      copy := s.*;
      OutF(data, copy.inner[i].color[i]);
      Out(data, copy.inner[i].flags[i]);
      OutF(data, copy.m[i][data.i[3]]);
   }
   Do(data, cast(*BOuter) data.memory);

   p := cast(*BOuter) data.memory;
   q := *p.inner[1].color[data.i[2]];
   q.* = 33;
   OutF(data, p.inner[1].color.z);

   // the index of a pointer to a vector is still the one of a vector
   vectors := cast(*f32x4) *data.f[0];
   OutF(data, vectors[data.i[1]].y);
   OutF(data, vectors[data.i[1]][data.i[3]]);

   local: BOuter;
   local.m[data.i[1]][data.i[2]] = 4;
   local.inner[data.i[1]].flags[data.i[3]] = true;
   m := local.m;
   OutF(data, m[1][data.i[2]]);
   Out(data, local.inner[1].flags.w);
   Out(data, local.inner[1].flags.z);
} @gputest

VectorSubscripts_Types :: (data: *TestData) {
   Do :: (data: *TestData, $V: Type) {
      p := cast(*V) data.memory;
      v: V;
      T :: #run type_of(V.{}.x);
      #if T == bool {
         for i: 0..2  { v[i] = data.i[i] == 1;  p.*[i] = !v[i];  Out(data, v[i]);  Out(data, p.*[i]); }
      } else {
         for i: 0..2  { v[i] = cast(T) (data.i[i] + 3);  p.*[i] = v[i] * 2;  p.*[i] += 1;  Out(data, cast(s64) v[i]);  Out(data, cast(s64) p.*[i]); }
      }
   }
   Do(data, bool3);
   Do(data, s8x3);
   Do(data, u8x4);
   Do(data, s16x3);
   Do(data, u16x4);
   Do(data, s32x3);
   Do(data, u32x4);
   Do(data, s64x3);
   Do(data, u64x4);
   Do(data, f32x3);
   Do(data, f64x4);
   b := s32x3.{ 1, 2, 3 } > data.i[1];
   Out(data, b[data.i[0]]);
   Out(data, b[data.i[1]]);
} @gputest

VectorSubscripts_Union :: (data: *TestData) {
   s: BUnion;
   p := cast(*BUnion) data.memory;
   for i: 0..3  { s.v[i] = data.f[i + 1];  p.v[i] = data.f[i + 2]; }
   s.v[1] += 1;
   s.v.zw[data.i[1]] = 6;
   for i: 0..3  { Out(data, s.u[i]);  Out(data, p.u[i]);  OutF(data, s.v[i]);  OutF(data, p.v[i]); }
} @gputest

// like an array: the index is evaluated once, and before the right side
VectorSubscripts_EvaluationOrder :: (data: *TestData) {
   v: f32x4;
   v[BCounted(data, 1)] += cast(f32) BCounted(data, 3);
   v[BCounted(data, 2)] = v[BCounted(data, 1)];
   i := data.i[1];
   v[i], i = 8, 3;
   for v_: f32.[v.x, v.y, v.z, v.w]  OutF(data, v_);
} @gputest
