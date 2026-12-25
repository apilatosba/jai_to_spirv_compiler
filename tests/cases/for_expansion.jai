// for_expansion

#scope_file

PIT :: struct { n: s32; }
for_expansion :: (p: PIT, body: Code, flags: For_Flags) #expand { for i: 0..p.n - 1 { `it := i * 2; `it_index := i; #insert body; } }
MCL :: (x: s32) #expand { Out(`data, x); for 0..1 { if it == 1 break; Out(`data, it); } }

#scope_export

ForExpansion_Q11 :: (data: *TestData) {
   p: PIT;
   p.n = 4;
   for p {
      if it == 2 continue;
      if it_index == 3 break;
      Out(data, it);
   }
   for v: p Out(data, v);
} @gputest

ForExpansion_Q20 :: (data: *TestData) {
   p := data;
   q := p.self;
   Out(data, ifx q == null then 1 else 0);
} @gputest

ForExpansion_Q21 :: (data: *TestData) {
   using data.pairs[2];
   Out(data, a);
   f := cast(f64) data.ulbig;
   OutD(data, f);
   OutF(data, cast(f32) data.ulbig);
   OutF(data, cast(f32) data.big);
} @gputest

ForExpansion_Q22 :: (data: *TestData) {
   x := data.i[1];
   Out(data, min(x, 5));
   Out(data, max(x, 5));
   OutF(data, abs(data.f[4]));
} @gputest

ForExpansion_Q23 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for * p Out(data, 1);
} @gputest

ForExpansion_Q24 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for < p Out(data, it);
} @gputest

ForExpansion_Q25 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for p {
      MCL(it);
      defer Out(data, 50);
      if it == 2 return;
   }
   Out(data, 99);
} @gputest
