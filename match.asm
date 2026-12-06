;
; match.asm - line_matches, substring search with case folding and word
; boundaries. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it always returns 0 (no
; match), which makes rengrep print nothing. Your job is to replace that
; with the search described below.
;
; The contract, from driver.c:
;
;       int line_matches(char *line, int linelen,
;                        char *pat, int patlen,
;                        int fold, int whole)
;
; so on the stack after a cdecl call:
;       [ebp+8]  = line
;       [ebp+12] = linelen
;       [ebp+16] = pat
;       [ebp+20] = patlen
;       [ebp+24] = fold
;       [ebp+28] = whole
;
; Return 1 in eax if pat occurs in line, 0 otherwise.
;
; Requirements from the manual:
;
;   * Use the x86 string instructions for the inner comparison. repe cmpsb
;     at minimum. A mov/cmp loop does not satisfy the activity.
;   * fold: compare case-insensitively WITHOUT modifying the buffer. Fold
;     in a register at comparison time. This path cannot use repe cmpsb
;     (it compares raw bytes), so a folding loop for that path is expected.
;   * whole: a match counts only when the byte before the match and the
;     byte after it are both non-word characters or absent. A failed
;     word-boundary check does NOT end the search. Keep scanning.
;   * The search bound is linelen - patlen, not linelen. Compare it with a
;     signed jump. When patlen is larger than linelen the difference is
;     negative. An unsigned jump reads it as enormous, and the scan runs
;     off the line into memory the process does not own and faults. This
;     is the Block 5 lesson.
;   * An empty pattern matches at every position, as it does in grep. A
;     rep prefix with ecx = 0 executes nothing and leaves the flags as they
;     were, so set ZF yourself before repe cmpsb. A bottom-tested folding
;     loop needs its own guard.
;   * Set cld explicitly. The direction flag persists across calls and
;     assuming it is clear is how a routine that works alone breaks when
;     called after something else.
;   * Preserve ebx, esi, edi, and ebp. Return in eax.
;   * No calls into the C standard library.
;
; Word characters are A-Z, a-z, 0-9, and _.
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _line_matches line_matches
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

segment .text
        global  _line_matches

_line_matches:
        enter   4,0             ; one local: [ebp-4] holds the result
        pusha                   ; pusha/popa preserve ebx, esi, edi for us

        cld                     ; cmpsb must advance upward

        mov     dword [ebp-4], 0        ; no match until proven otherwise

        ; limit = linelen - patlen, signed. A negative limit (pattern
        ; longer than the line) makes the scan never run.
        mov     ebx, [ebp+12]           ; ebx = linelen
        sub     ebx, [ebp+20]           ; ebx = linelen - patlen
        xor     edx, edx                ; edx = start, the match offset

.search:
        ; Signed jump: stop once start > limit. For patlen == 0 the
        ; limit is linelen, so the empty pattern gets positions
        ; 0..linelen, one past the last byte, as grep does.
        cmp     edx, ebx
        jg      .done

        mov     ecx, [ebp+20]   ; ecx = patlen
        mov     esi, [ebp+16]   ; esi = pat
        mov     eax, [ebp+8]    ; eax = line
        lea     edi, [eax+edx]  ; edi = line + start

        cmp     dword [ebp+24], 0
        jne     .fold_path

        ; Exact path. test sets ZF when ecx is zero; repe cmpsb with
        ; ecx = 0 executes nothing and leaves the flags alone, so
        ; without it je would read whatever ZF held before.
        test    ecx, ecx
        repe cmpsb
        je      .maybe_whole
        jmp     .next

.fold_path:
        ; Folding path. cmpsb compares raw bytes, so fold both sides in
        ; registers, one byte at a time. The loop is bottom-tested and
        ; would compare one byte past a zero count, hence the guard.
        test    ecx, ecx
        jz      .maybe_whole    ; matched, nothing to fold

.fold_loop:
        mov     al, [esi]       ; pattern byte
        cmp     al, 'A'
        jb      .fold_pat_done
        cmp     al, 'Z'
        ja      .fold_pat_done
        add     al, 32          ; 'a' - 'A'
.fold_pat_done:
        mov     ah, [edi]       ; line byte
        cmp     ah, 'A'
        jb      .fold_line_done
        cmp     ah, 'Z'
        ja      .fold_line_done
        add     ah, 32
.fold_line_done:
        cmp     al, ah
        jne     .next
        inc     esi
        inc     edi
        dec     ecx
        jnz     .fold_loop
        ; all patlen bytes matched, folded

.maybe_whole:
        cmp     dword [ebp+28], 0
        je      .matched

        ; The byte before the match must be non-word or absent. A word
        ; character here rejects only this position; keep scanning.
        test    edx, edx
        jz      .before_ok      
        mov     eax, [ebp+8]
        mov     al, [eax+edx-1] ; line[start - 1]
        call    is_word
        jz      .next

.before_ok:
        ; The byte after the match must be non-word or absent.
        mov     eax, edx
        add     eax, [ebp+20]   ; eax = start + patlen
        cmp     eax, [ebp+12]
        je      .matched        ; the match ends exactly at linelen
        mov     ecx, [ebp+8]
        mov     al, [ecx+eax]   ; line[start + patlen]
        call    is_word
        jz      .next
        ; both sides are boundaries: a whole word

.matched:
        mov     dword [ebp-4], 1

.done:
        popa
        mov     eax, [ebp-4]    ; popa restores eax, so the result is
        leave                   ; parked in the local while the search runs
        ret

.next:
        inc     edx
        jmp     .search

;
; is_word - al holds a byte. Returns ZF = 1 when the byte is a word
; character (A-Z, a-z, 0-9, _), ZF = 0 otherwise. 
;
is_word:
        cmp     al, '0'
        jb      .not_word
        cmp     al, '9'
        jbe     .word
        cmp     al, 'A'
        jb      .not_word
        cmp     al, 'Z'
        jbe     .word
        cmp     al, '_'
        je      .word
        cmp     al, 'a'
        jb      .not_word
        cmp     al, 'z'
        jbe     .word
.not_word:
        or      al, 1           ; 1 is never 0, so ZF = 0
        ret
.word:
        xor     eax, eax        ; ZF = 1
        ret
