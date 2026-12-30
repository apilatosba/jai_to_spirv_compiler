#load "cases/pointers_defaults_using.jai";
#load "cases/as_members_null.jai";
#load "cases/while_if.jai";
#load "cases/using.jai";
#load "cases/constants_switch.jai";
#load "cases/operators.jai";
#load "cases/struct_operators.jai";
#load "cases/variants.jai";
#load "cases/loops_evaluation_order.jai";
#load "cases/arithmetic.jai";
#load "cases/bools.jai";
#load "cases/flags_layout.jai";
#load "cases/procedures.jai";
#load "cases/for_expansion.jai";
#load "cases/workgroup.jai";
#load "cases/scopes.jai";
#load "cases/scopes_arrays_ranges.jai";
#load "cases/swizzle.jai";
#load "cases/multiple_assignment.jai";
#load "cases/vector_comparisons.jai";
#load "cases/vector_subscripts.jai";
#load "cases/images.jai";
#load "cases/image_atomics.jai";
#load "cases/image_kinds.jai";
#load "cases/bit_fields.jai";
#load "cases/math.jai";

Basics :: (data: *TestData) {
   sum: s32 = 0;
   for data.i  sum += it;
   Out(data, sum);
   Out(data, data.ints[3]);
   OutF(data, data.pairs[2].b);
   Out(data, data.l[1]);
   Out(data, data.n[5] >> 1);
} @gputest
