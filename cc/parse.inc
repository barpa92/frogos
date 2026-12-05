; Rospo - parse.inc: strutture e simboli condivisi dalle parti del parser

; VarScope
VS_VAR      equ 0
VS_TYPEDEF  equ 8
VS_ENUMTY   equ 16
VS_ENUMVAL  equ 24
VS_SIZE     equ 32
; Scope
SC_NEXT     equ 0
SC_VARS     equ 8
SC_TAGS     equ 32
SC_SIZE     equ 56
; VarAttr
VA_TYPEDEF  equ 0
VA_STATIC   equ 8
VA_EXTERN   equ 16
VA_INLINE   equ 24
VA_TLS      equ 32
VA_ALIGN    equ 40
VA_SIZE     equ 48
; Initializer
IN_NEXT     equ 0
IN_TY       equ 8
IN_TOK      equ 16
IN_FLEX     equ 24
IN_EXPR     equ 32
IN_CHILD    equ 40
IN_MEM      equ 48
IN_SIZE     equ 56
; InitDesg
ID_NEXT     equ 0
ID_IDX      equ 8
ID_MEMBER   equ 16
ID_VAR      equ 24
ID_SIZE     equ 32

; builtin (N_VAL dei nodi ND_BUILTIN)
BI_CLZ      equ 1
BI_CTZ      equ 2
BI_POPCOUNT equ 3
BI_BSWAP16  equ 4
BI_BSWAP32  equ 5
BI_BSWAP64  equ 6
BI_TRAP     equ 7
BI_FFS      equ 8
BI_CLRSB    equ 9
BI_PARITY   equ 10
BI_FRAME    equ 11
BI_RETADDR  equ 12
BI_INF      equ 13      ; __builtin_inf / huge_val
BI_NAN      equ 14
BI_FENCE    equ 15
BI_EXPECT   equ 16
BI_ASSUME   equ 17

extern scope, locals, globals, current_fn, cur_attr_align, cur_attr_packed
extern cur_attr_weak, cur_attr_alias, cur_attr_section, cur_attr_ctor, cur_attr_dtor
extern cur_attr_asm, pack_val
extern new_node, new_binary, new_unary, new_num, new_long, new_ulong, new_var_node
extern new_vla_ptr, new_cast, new_lvar, new_gvar, new_anon_gvar, new_unique_name
extern new_string_literal, get_ident, find_var, find_tag, find_typedef, push_scope
extern enter_scope, leave_scope, declspec, declarator, abstract_declarator, typename_
extern is_typename, skip_attrs, type_suffix, compute_vla_size, new_alloca, declaration
extern lvar_initializer, gvar_initializer, eval, eval2, eval_double, is_const_expr
extern const_expr, conditional, assign, expr, compound_stmt, stmt, new_add, new_sub
extern to_assign, struct_ref, get_struct_member, parse_typedef, is_function_tok
extern function_def, global_variable, builtin_alloca, cast_, unary, mul, postfix
extern align_to, static_assert_, pragma_pack, initializer_expr
extern add_type, is_integer, is_flonum, is_numeric, is_compatible, copy_type, pointer_to
extern func_type, array_of, vla_of, enum_type, struct_type, new_type, get_common_type
extern brk_label, cont_label, current_switch, gotos, labels
