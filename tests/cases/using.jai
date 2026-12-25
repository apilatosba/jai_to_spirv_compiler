// what a using refers to when its base changes after it

#scope_file

GW :: struct { p: *TestPair; k: s32; }
GA :: struct { arr: [4] TestPair; }

GI :: struct { using pair: TestPair; c: s32; }

GW2 :: struct { d: *TestData; k: s32 = 3; }

#scope_export

Using_G5 :: (data: *TestData) {
   w: GW;
   w.p = *data.pairs[1];
   using w.p;
   Out(data, a);
   w.p = *data.pairs[2];
   Out(data, a);
} @gputest

Using_G6 :: (data: *TestData) {
   w: GW;
   w.p = *data.pairs[1];
   using w.p.*;
   Out(data, a);
   w.p = *data.pairs[2];
   Out(data, a);
} @gputest

Using_G7 :: (data: *TestData) {
   p := *data.pairs[1];
   using p.*;
   p = *data.pairs[2];
   Out(data, a);
} @gputest

Using_G8 :: (data: *TestData) {
   for i: 0..2 {
      using data.pairs[i];
      Out(data, a);
      a = 5;
   }
} @gputest

Using_G9 :: (data: *TestData) {
   w: GA;
   w.arr[1].a = 5;
   w.arr[2].a = 6;
   i := 1;
   using w.arr[i];
   Out(data, a);
   i = 2;
   Out(data, a);
} @gputest

Using_G10 :: (data: *TestData) {
   i := 1;
   using data.pairs[i];
   Out(data, a);
   i = 2;
   Out(data, a);
} @gputest

Using_G11 :: (data: *TestData) {
   i := 1;
   using *data.pairs[i];
   Out(data, a);
   i = 2;
   Out(data, a);
} @gputest

Using_G12 :: (data: *TestData) {
   p := data.pairs;
   using p[1];
   Out(data, a);
   p += 1;
   Out(data, a);
} @gputest

Using_G13 :: (data: *TestData) {
   w: [2] GW;
   w[0].p = *data.pairs[1];
   w[1].p = *data.pairs[2];
   i:=0;
   using w[i].p;
   Out(data, a);
   i = 1;
   Out(data, a);
   w[0].p = *data.pairs[3];
   Out(data, a);
} @gputest

Using_G14 :: (data: *TestData) {
   w: [2] GI;
   w[1].a = 4;
   i:=0;
   using w[i].pair;
   i = 1;
   Out(data, a);
} @gputest

Using_G15 :: (data: *TestData) {
   p := cast(*GI) data.memory;
   p.a = 4;
   q := p;
   using q.pair;
   Out(data, a);
   q += 1;
   Out(data, a);
} @gputest

Using_G16 :: (data: *TestData) {
   p := data.pairs;
   pp := cast(**TestPair) data.memory;
   pp.* = p;
   using pp.*;
   Out(data, a);
   pp.* = p + 1;
   Out(data, a);
   pp[0] = null;
   pp[1] = null;
} @gputest

Using_G17 :: (data: *TestData) {
   p := data.pairs;
   pp := cast(**TestPair) data.memory;
   pp.* = p;
   using pp.*.*;
   Out(data, a);
   pp.* = p + 1;
   Out(data, a);
   pp[0] = null;
   pp[1] = null;
} @gputest

Using_G18 :: (data: *TestData) {
   p := data.pairs;
   pp := cast(**TestPair) data.memory;
   pp.* = p;
   pp[1] = p + 2;
   using pp[0];
   Out(data, a);
   pp[0] = p + 1;
   Out(data, a);
   pp[0] = null;
   pp[1] = null;
} @gputest

Using_G19 :: (data: *TestData) {
   p := cast(*void) data.pairs;
   using cast(*TestPair) p;
   Out(data, a);
   p = *data.pairs[2];
   Out(data, a);
} @gputest

Using_G20 :: (data: *TestData) {
   p := data.pairs;
   using p[1];
   Out(data, a);
} @gputest

Using_G22 :: (data: *TestData) {
   e: GW2;
   {
      using e;
      Out(data, k);
      d = data;
      e.k = 9;
      Out(data, k);
      Out(data, d.i[4]);
      k = 10;
   }
   Out(data, e.k);
} @gputest

Using_G23 :: (data: *TestData) {
   v: [] TestPair;
   v.data = data.pairs;
   v.count = 4;
   using v[1];
   Out(data, a);
   v.data += 1;
   Out(data, a);
} @gputest

Using_G24 :: (data: *TestData) {
   for data.i {
      if it > 3 break;
      using data.pairs[it];
      b += 1;
      OutF(data, b);
   }
} @gputest

Using_G25 :: (data: *TestData) {
   using p := *data.pairs[1];
   Out(data, a);
   p = *data.pairs[2];
   Out(data, a);
} @gputest

Using_G26 :: (data: *TestData) {
   v: [3] f32x3;
   v[1].y = 3;
   n := 1;
   using v[n];
   n = 0;
   OutF(data, y);
   y = 5;
   OutF(data, v[1].y);
} @gputest
