;
; lines.asm - index_lines, a file buffer to a list of lines. Callable from C.
;
; This is your starting point: it assembles and links as-is, so the build
; works before you write any code. Right now it returns 0 lines, which makes
; rengrep print nothing. Your job is to replace that with the index
; described below.
;
; The contract, from driver.c:
;
;       int max                     [ebp+20]
;       struct line *out            [ebp+16]
;       int len                     [ebp+12]
;       char *buf                   [ebp+8]
;
;       struct line { int offset; int length; };
;
; Fill out with one entry per line and return the number of entries
; written. The capacity is a hard limit: stop when out is full and return
; what you wrote. max == 0 writes nothing and returns 0.
;
; Requirements from the manual:
;
;   * A line's length EXCLUDES its trailing newline.
;   * A file with no trailing newline still indexes its last line.
;   * An empty file (len == 0) has zero lines.
;   * Preserve ebx, esi, edi, and ebp. Return the count in eax.
;   * No calls into the C standard library.
;
; The manual calls this "buffer to line index". Walk the buffer, find the
; newlines yourself, and record where each line starts and how long it
; is. The driver reads the file into one buffer and uses your index to
; treat it as a list of lines.
;

; Windows C puts a leading underscore on every exported name. Linux C does
; not. The Makefile passes -d ELF_TYPE on Linux. This block then respells
; the names below to match. asm_io.inc does the same for _asm_main in the
; bootcamp blocks. Leave this block alone.
%ifdef ELF_TYPE
  %define _index_lines index_lines
  section .note.GNU-stack noalloc noexec nowrite progbits
%endif

; struct line layout, from driver.c
%define LINE_OFFSET 0           ; int offset: distance from buf to line start
%define LINE_LEN    4           ; int length: excludes the '\n'
%define LINE_SIZE   8           ; sizeof(struct line)

segment .text
        global  _index_lines

_index_lines:
        enter   4,0             ; one local: [ebp-4] holds the return count
        pusha                   ; pusha/popa preserve ebx, esi, edi for us

        cld                     ; scasb must advance upward
        mov     edi, [ebp+8]    ; edi = scan pointer, starts at buf
        mov     ecx, [ebp+12]   ; ecx = bytes remaining
        mov     edx, [ebp+16]   ; edx = next struct line slot in out
        xor     ebx, ebx        ; ebx = number of lines written

.next_line:
        ; Signed jumps on purpose: a zero or negative count means stop.
        test    ecx, ecx
        jle     .done           ; no bytes left: an empty file, or the
                                ; buffer ended right after a '\n', so no
                                ; extra empty line is added
        cmp     ebx, [ebp+20]
        jge     .done           ; out is full: never write past max
                                ; (max == 0 also lands here)

        mov     esi, edi        ; esi = pointer to the start of this line
        mov     al, 10          ; '\n'
        repne scasb             ; scan forward until '\n' or ecx hits 0
        jne     .no_newline     ; ZF=0: ran out of bytes with no '\n'

        mov     eax, edi        ; found it: edi is one past the '\n'
        sub     eax, esi
        dec     eax             ; length excludes the '\n'
        jmp     .store

.no_newline:
        ; Last line with no trailing newline. edi is at the end of buf,
        ; and the bytes from esi up to there are still a line.
        mov     eax, edi
        sub     eax, esi

.store:
        mov     [edx + LINE_LEN], eax   ; length first, which frees eax
        mov     eax, esi
        sub     eax, [ebp+8]            ; pointer -> offset from buf
        mov     [edx + LINE_OFFSET], eax
        add     edx, LINE_SIZE
        inc     ebx
        jmp     .next_line

.done:
        mov     [ebp-4], ebx    ; popa will overwrite eax, so park the
                                ; count in the local
        popa
        mov     eax, [ebp-4]    ; return the count
        leave
        ret