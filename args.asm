;
; args.asm - parse_args, the command line to a flag set, a pattern, and a
; file name. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it returns -1, which makes
; rengrep print its usage line for every command. Nothing else runs until
; this routine works, so write it first. It is the shortest of the four.
;
; The contract, from driver.c:
;
;       struct args *out            [ebp+16]
;       char **argv                 [ebp+12]
;       int argc                    [ebp+8]
;
;       int parse_args(int argc, char **argv, struct args *out)
;
;       struct args { int flags; char *pattern; char *path; };
;                     +0         +4             +8
;
;       FLAG_N = 1, FLAG_C = 2, FLAG_V = 4, FLAG_I = 8, FLAG_W = 16
;
; Fill out and return 0. Return -1 when the pattern or the file is missing,
; or when a third positional token appears. Return the offending character,
; as a positive number, on an unknown flag. The driver prints it.
;
; Requirements from the manual:
;
;   * A token whose first byte is '-' and whose second byte is not NUL is a
;     flag group, wherever it appears. -nvi is -n -v -i. "-" alone is not a
;     flag group.
;   * Every other token is positional. The first is the pattern, the second
;     is the file.
;   * Keep the flag characters in a table, in bit order, and find each one
;     with scasb. The bit is 1 shifted left by the table index. A chain of
;     cmp/je is the structure the rubric marks down.
;   * Set cld explicitly. scasb honours the direction flag.
;   * Preserve ebx, esi, edi, and ebp. Return in eax.
;   * No calls into the C standard library.
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _parse_args parse_args
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

segment .text
        global  _parse_args

_parse_args:
        ; Reserve locals for the return value and the current argv index.
        enter   8,0
        pusha

        ; Keep the output structure in ebx and initialize all three fields.
        mov     ebx, [ebp+16]
        mov     dword [ebx], 0
        mov     dword [ebx+4], 0
        mov     dword [ebx+8], 0

        ; argv[0] is the program name; parsing starts at argv[1].
        mov     dword [ebp-8], 1

parse_loop:
        ; Stop once every argument has been visited.
        mov     ecx, [ebp-8]
        cmp     ecx, [ebp+8]
        jge     finish

        ; Load the current argument string from argv[index].
        mov     esi, [ebp+12]
        mov     esi, [esi+ecx*4]

        ; A dash followed by a character starts a flag group; "-" is positional.
        cmp     byte [esi], '-'
        jne     positional
        cmp     byte [esi+1], 0
        je      positional

        ; Examine each flag character after the leading dash.
        mov     edx, 1
flag_char_loop:
        mov     al, [esi+edx]
        cmp     al, 0
        je      advance

        ; Search the flag table. Its position determines the flag bit.
        cld
        mov     edi, flag_table
        mov     ecx, 5
        repne   scasb
        jne     unknown_flag

        ; scasb decrements ecx on a match; convert the remaining count
        ; to a zero-based table index and set that bit in out->flags.
        mov     eax, ecx
        mov     ecx, 4
        sub     ecx, eax
        mov     eax, 1
        shl     eax, cl
        or      [ebx], eax

        inc     edx
        jmp     flag_char_loop

unknown_flag:
        ; Return the unrecognized flag byte as a positive integer.
        movzx   eax, al
        mov     [ebp-4], eax
        jmp     return

positional:
        ; Assign positional arguments in order: pattern, then file path.
        cmp     dword [ebx+4], 0
        jne     check_path
        mov     [ebx+4], esi
        jmp     advance

check_path:
        ; A third positional argument is invalid.
        cmp     dword [ebx+8], 0
        jne     too_many
        mov     [ebx+8], esi
        jmp     advance

too_many:
        ; Use -1 for invalid or incomplete positional arguments.
        mov     dword [ebp-4], -1
        jmp     return

advance:
        ; Continue with the next argv entry.
        mov     ecx, [ebp-8]
        inc     ecx
        mov     [ebp-8], ecx
        jmp     parse_loop

finish:
        ; A valid parse requires both a pattern and a file path.
        cmp     dword [ebx+4], 0
        je      missing
        cmp     dword [ebx+8], 0
        je      missing
        mov     dword [ebp-4], 0
        jmp     return

missing:
        ; Match the same error result used for excess positionals.
        mov     dword [ebp-4], -1

return:
        ; Restore callee-saved registers, then return the saved result in eax.
        popa
        mov     eax, [ebp-4]
        leave
        ret

segment .data
; Table order matches FLAG_N, FLAG_C, FLAG_V, FLAG_I, and FLAG_W bit positions.
flag_table:
        db 'n', 'c', 'v', 'i', 'w'
