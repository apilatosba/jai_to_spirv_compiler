// while and if conditions, named loops

#scope_file

DE :: enum_flags u32 { A; B; C; }

#scope_export

WhileIf_D7 :: (data: *TestData) {
   p := data.ints;
   while p {
      Out(data, p.*);
      p += 1;
      if p.* > 103 p = null;
   }
} @gputest

WhileIf_D8 :: (data: *TestData) {
   x := 3.0;
   while x {
      OutF(data, x);
      x -= 1;
   }
} @gputest

WhileIf_D9 :: (data: *TestData) {
   v: [] s32;
   v.data = data.ints;
   v.count = 2;
   if v Out(data, 1);
   v.count = 0;
   if v Out(data, 2);
   if !v Out(data, 3);
} @compileerror @"cant cast [] s32 to bool"

WhileIf_D10 :: (data: *TestData) {
   v: [] s32;
   v.data = data.ints;
   v.count = 2;
   while v {
      Out(data, v[0]);
      v.data += 1;
      v.count -= 1;
   }
} @compileerror @"a [] s32 cant be converted to a bool"

WhileIf_D11 :: (data: *TestData) {
   while a := data.i[3] > 0 {
      while b := data.i[4] > 0 {
         data.i[4] -= 1;
         if data.i[4] == 2 continue b;
         if data.i[4] == 1 break a;
         Out(data, data.i[4]);
      }
      data.i[3] -= 1;
   }
   Out(data, data.i[3]);
} @gputest

WhileIf_D12 :: (data: *TestData) {
   for i: 0..3 {
      for j: 0..3 {
         if j == 2 continue i;
         if i == 2 break i;
         Out(data, i * 10 + j);
      }
   }
} @gputest

WhileIf_D13 :: (data: *TestData) {
   for i: 0..3 {
      while c := data.i[5] > 0 {
         data.i[5] -= 1;
         defer Out(data, 7);
         if data.i[5] == 3 continue i;
         Out(data, data.i[5]);
      }
   }
} @gputest

WhileIf_D14 :: (data: *TestData) {
   f := cast(DE) data.i[3];
   if f & .A Out(data, 1);
   if f & .C Out(data, 2);
   while f & .B {
      f &= ~.B;
      Out(data, 3);
   }
   x := ifx f & .A then 5 else 6;
   Out(data, x);
   Out(data, ifx f & .C 1 else 0);
} @gputest

WhileIf_D15 :: (data: *TestData) {
   while true {
      data.i[0] += 1;
      if data.i[0] == 3 continue;
      if data.i[0] > 5 break;
      Out(data, data.i[0]);
   }
} @gputest

WhileIf_D16 :: (data: *TestData) {
   a: [4] s32;
   if a Out(data, 1);
   if data.i Out(data, 2);
   s := data.pairs[2];
} @compileerror @"cant cast [4] s32 to bool"
