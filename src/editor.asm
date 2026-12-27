;=============================================================================
; РЕДАКТОР «МИКРОН», первая версия (1987)
;=============================================================================

editor:             jmp start

;-----------------------------------------------------------------------------
; Переходы на Монитор
; Редактор вызывает Монитор только отсюда: чтобы перенести его на другую
; машину, достаточно исправить эту таблицу.
;-----------------------------------------------------------------------------
ed_getc:            jmp mon_getc
ed_tape_out:        mov c,a                       ; байт A на ленту
                    jmp mon_tape_out
ed_putc:            jmp mon_putc                  ; символ C на экран
ed_tape_in:         jmp mon_tape_in
ed_puts:            jmp mon_puts
ed_exit:            jmp mon_start                 ; УС+Е - выход в Монитор
ed_screen_on:       push psw
                    call mon_screen_on
                    pop psw
                    ret
                    nop
                    nop

;-----------------------------------------------------------------------------
; Запуск
; Текст не показывается: ed_old_len = 0FFh значит «текущей строки нет».
;-----------------------------------------------------------------------------
start:              lxi sp,stack_top
                    lxi h,ed_msg_title            ; «ED.*МИКРОН*» и «*»
                    call ed_puts
ed_text_ptr         equ $+1                       ; адрес начала текста (операнд LXI H)
                    lxi h,text_start              ; адрес берут и отсюда: LHLD ed_text_ptr
                    jmp @skip
                    ret                           ; не используется
                    nop
                    nop
@skip:              shld ed_page
                    call ed_find_text_end
                    shld ed_text_end
                    call ed_clear_line_buf        ; здесь же A = 0
                    xchg
                    sta ed_new_len
                    dcr a
                    sta ed_old_len
                    sta ed_col

;-----------------------------------------------------------------------------
; Главный цикл редактора
; Клавиша ищется в ed_keys, а после АР2 - в ed_commands. Остальные символы
; записываются в строку.
;-----------------------------------------------------------------------------
ed_wait_key:        lxi b,ed_wait_key             ; адрес возврата команд
                    push b                        ; сюда вернётся любая команда
                    call ed_getkey                ; Z - была нажата АР2
                    lxi d,ed_commands
                    cz ed_dispatch
                    jz ed_beep
                    lxi d,ed_keys                 ; обычная клавиша: управление курсором
                    call ed_dispatch
                    mov a,c
                    cpi ' '
                    jc ed_beep
                    call ed_check_eol             ; правее конца строки писать нельзя
                    push b
                    lda ed_insert_mode            ; вставка выключена, только если здесь 1
                    dcr a
                    cnz ed_insert_char
                    pop b
ed_put_char:        mov m,c                       ; записать символ

;-----------------------------------------------------------------------------
; Курсор вправо
;-----------------------------------------------------------------------------
ed_right:           mov a,m
                    call ed_check_cr
                    lda ed_col
                    inr a
                    cpi max_col                   ; не дальше 63-й позиции
                    jp ed_beep
                    sta ed_col
                    inx h
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Переход по таблице клавиш
; Вход: C - код, DE - таблица из записей «код, адрес», в конце 0.
; Найденная команда получает управление вместо возврата, HL сохраняется.
;-----------------------------------------------------------------------------
ed_dispatch:        xchg
                    push d
@loop:              mov a,m
                    ora a                         ; конец таблицы - вернуться к вызвавшему
                    xchg
                    pop h
                    rz
                    push h
                    xchg
                    cmp c
                    inx h
                    mov e,m
                    inx h
                    mov d,m
                    inx h
                    jnz @loop
                    pop h
                    pop psw                       ; снять адрес возврата, вместо него - команда
                    push d
                    ret

;-----------------------------------------------------------------------------
; Ввод клавиши
; Выход: A = C = код; Z - перед клавишей нажата АР2.
;-----------------------------------------------------------------------------
ed_getkey:          call ed_getkey_raw
                    rnz
@loop:              call ed_getkey_raw            ; повторные АР2 пропустить
                    jz @loop
                    xra a
                    mov a,c
                    ret

;-----------------------------------------------------------------------------
; Клавиша; Z - это АР2
;-----------------------------------------------------------------------------
ed_getkey_raw:      call ed_getc
                    mov c,a
                    cpi key_ar2
                    ret

;-----------------------------------------------------------------------------
; АР2 L: поиск
;-----------------------------------------------------------------------------
ed_cmd_find:        call ed_ask
                    lxi h,ed_pattern
                    call ed_input                 ; C (СТР) не проверяется: ищется то, что набрано
                    mov a,m
                    cpi cr                        ; пустой образец
                    jz ed_redraw
                    mov b,h
                    mov c,l
                    lhld ed_text_ptr

;-----------------------------------------------------------------------------
; Искать образец с позиции HL
; Вход: BC - образец, HL - место в тексте.
;-----------------------------------------------------------------------------
ed_find:            xchg
                    lhld ed_text_end
                    xchg
                    dcx b
@loop:              push b
                    push h
@loop2:             inx b
                    ldax b
                    cpi cr
                    jz @found                     ; конец образца: найдено
                    cmp m
                    inx h
                    jz @loop2
                    call ed_cmp_hl_de
                    jnc ed_find_fail              ; конец текста
                    pop h                         ; продолжить со следующего символа
                    pop b
                    inx h
                    jmp @loop
@found:             pop b                         ; BC не нужны, HL - за найденным куском
                    pop b
                    xchg
                    lhld ed_text_ptr
                    xchg
                    call ed_line_start            ; найти начало строки
                    inx h
                    jmp ed_show_page

;-----------------------------------------------------------------------------
; Показать страницу заново
;-----------------------------------------------------------------------------
ed_redraw:          lhld ed_page
                    jmp ed_show_page

;-----------------------------------------------------------------------------
; Не найдено: «?» и запуск заново
;-----------------------------------------------------------------------------
ed_find_fail:       mvi c,'?'
                    call ed_putc
ed_restart:         call ed_beep
                    jmp start

;-----------------------------------------------------------------------------
; Приглашение команды: очистить экран и напечатать букву
;-----------------------------------------------------------------------------
ed_ask:             push b
                    call ed_store_line
                    mvi c,key_clear
                    call ed_putc
                    pop b
                    mov a,c
ed_ask_char:        call ed_print_a
                    mvi c,' '
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Курсор в начало экрана
;-----------------------------------------------------------------------------
ed_home:            mvi c,key_home
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Вывести символ C, A раз по B штук
; Так курсор ставится на место: ПС или ВПРАВО нужное число раз.
;-----------------------------------------------------------------------------
ed_move_cursor:     dcr b
                    rm
ed_repeat:          dcr a
                    rm
                    push b
@loop:              call ed_putc
                    dcr b
                    jp @loop
                    pop b
                    jmp ed_repeat

;-----------------------------------------------------------------------------
; Ввод строки в ed_line
; Выход: C - нажата СТР (отказ).
;-----------------------------------------------------------------------------
ed_input_line:      lxi h,ed_line
                    call ed_clear_line_buf        ; здесь же A = 0
ed_input:           push h
                    sta ed_col
ed_input_loop:      call ed_print_cursor_mark
ed_input_key:       call ed_getkey
                    ora a
                    jz ed_input_bad
                    cpi key_home
                    jz ed_input_bad
                    cpi tab
                    jnz @not_tab
                    call ed_input_tab
                    jmp ed_input_loop
@not_tab:           mov c,a
                    cpi key_clear
                    jz ed_input_cancel            ; СТР - выход с C = 1
                    cpi key_left
                    jz ed_input_left
                    cpi key_right
                    jz ed_input_right
                    cpi key_up
                    jz ed_input_bad
                    cpi key_down
                    jz ed_input_bad
                    mov m,c
                    cpi cr
                    jnz ed_input_right
                    lda ed_col                    ; ВК: строка до курсора включительно
                    inr a
                    sta ed_new_len
                    pop h
                    jmp ed_crlf
ed_input_cancel:    pop h
                    stc
                    ret
ed_input_right:     mov a,m
                    ora a                         ; правее набранного нельзя
                    jz ed_input_bad
                    lda ed_col
                    inr a
                    cpi max_col                   ; 63 символа - больше некуда
                    jz ed_input_bad
                    sta ed_col
                    cpi max_col-8                 ; с 55-й позиции - звонок
                    cz ed_beep
                    mov c,m
                    inx h
                    inx d
                    call ed_putc
                    jmp ed_input_loop
ed_input_left:      lda ed_col
                    dcr a
                    jm ed_input_bad
                    dcx h
                    dcx d
                    sta ed_col
                    call ed_putc
                    jmp ed_input_key

;-----------------------------------------------------------------------------
; Напечатать указатель ввода и вернуться влево
;-----------------------------------------------------------------------------
ed_print_cursor_mark:
                    mvi c,0Eh
                    call ed_putc
ed_bs:              mvi c,key_left
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Недопустимая клавиша: звонок и снова ввод
;-----------------------------------------------------------------------------
ed_input_bad:       call ed_beep
                    jmp ed_input_loop

;-----------------------------------------------------------------------------
; Табуляция: пробелы до столбца, кратного 8
;-----------------------------------------------------------------------------
ed_input_tab:       lda ed_col
                    ani 7
                    mov d,a
                    mvi a,8
                    sub d
                    mov d,a
@loop:              lda ed_col
                    inr a
                    cpi max_col
                    jz ed_beep
                    sta ed_col
                    mvi c,' '
                    mov m,c
                    call ed_putc
                    inx h
                    dcr d
                    rz
                    jmp @loop

;-----------------------------------------------------------------------------
; Если под курсором конец строки или текста - звонок и выход из команды
;-----------------------------------------------------------------------------
ed_check_eol:       mov a,m
                    ora a
                    jz ed_abort
ed_check_cr:        cpi cr
                    rnz
ed_abort:           pop psw                       ; снять адрес возврата: команда прекращается
ed_beep:            push b
                    mvi c,bell
                    mvi b,25                      ; 25 раз код 7
@loop:              call ed_putc
                    dcr b
                    jnz @loop
                    pop b
                    ret

;-----------------------------------------------------------------------------
; Сравнить HL и DE
;-----------------------------------------------------------------------------
ed_cmp_hl_de:       mov a,h
                    cmp d
                    rnz
                    mov a,l
                    cmp e
                    ret

;-----------------------------------------------------------------------------
; Показать страницу с адреса HL; курсор - в последней строке
;-----------------------------------------------------------------------------
ed_show_page:       call ed_home
                    shld ed_page
                    xra a
                    sta ed_col
                    mvi b,page_lines
@loop:              mvi c,max_col                 ; 63 символа в строке
                    call ed_clear_line_buf
@loop2:             mov a,m
                    stax d
                    cpi cr
                    jnz @not_cr
                    mvi a,'*'                     ; конец строки помечен звёздочкой
                    call ed_print_a
                    push b                        ; остаток строки - пробелы
                    mov b,c
                    mvi a,1
                    mvi c,' '
                    call ed_move_cursor
                    pop b
                    inx h
                    mov a,m
                    dcx h
                    inr a                         ; конец текста - байт 0FFh
                    jz @last
                    dcr b
                    jz @full
                    inx h
                    jmp @loop
@last:              dcr b
@full:              mvi a,key_left                ; курсор - на начало последней строки
                    call ed_print_a
                    call ed_print_a
                    mvi a,max_col
                    sub c
                    mov c,a                       ; длина строки без ВК
                    sta ed_old_len
                    sta ed_new_len
                    mvi a,page_lines-1            ; номер последней строки на экране
                    sub b
                    sta ed_row
                    mov a,c
                    cma
                    inr a
                    jz @empty
                    mov c,a
                    mvi b,0FFh
                    dad b                         ; HL - начало строки
@empty:             shld ed_cur_line
                    lxi d,ed_line
                    xchg
                    jmp ed_clear_below
@not_cr:            dcr c
                    jz ed_long_line
                    call ed_print_a
                    inx h
                    inx d
                    jmp @loop2

;-----------------------------------------------------------------------------
; Напечатать A
;-----------------------------------------------------------------------------
ed_print_a:         push b
                    mov c,a
                    call ed_putc
                    pop b
                    ret

;-----------------------------------------------------------------------------
; Курсор влево
;-----------------------------------------------------------------------------
ed_left:            lda ed_col
                    dcr a
                    jm ed_beep
                    sta ed_col
                    dcx h
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Ошибки: «ОШИБКА:» и причина; затем запуск заново
;-----------------------------------------------------------------------------
ed_long_line:       lxi d,ed_msg_long             ; «длинная строка»
ed_fatal:           lxi h,ed_msg_error            ; «ошибка:»
                    call ed_puts
                    xchg
ed_fatal_puts:      call ed_puts
                    jmp ed_restart

;-----------------------------------------------------------------------------
; Курсор вверх
;-----------------------------------------------------------------------------
ed_up:              call ed_leave_line_up
                    jm ed_home_or_scroll
                    lhld ed_cur_line
                    call ed_prev_line
ed_load_next:       inx h

;-----------------------------------------------------------------------------
; Сделать HL текущей строкой и скопировать её в ed_line
; Выход: HL - символ под курсором.
;-----------------------------------------------------------------------------
ed_load_line:       shld ed_cur_line
                    call ed_clear_line_buf
                    push d
                    mvi b,0
@loop:              mov a,m
                    stax d
                    cpi cr
                    jz @is_cr
                    inr b
                    inx h
                    inx d
                    jmp @loop
@is_cr:             mov a,b                       ; длина строки без ВК
                    sta ed_old_len
                    sta ed_new_len
                    pop h
                    lda ed_col
                    mov e,a
                    mvi d,0
                    dad d
                    ret

;-----------------------------------------------------------------------------
; HL = конец строки перед предыдущей
; В начале текста - показать страницу и выйти из команды.
;-----------------------------------------------------------------------------
ed_prev_line:       dcx h
ed_line_start:      pop b                         ; адрес возврата - в BC, на случай начала текста
@loop:              dcx h
                    call ed_cmp_hl_de
                    jz ed_show_page
                    mov a,m
                    cpi cr
                    jnz @loop
                    push b
                    ret

;-----------------------------------------------------------------------------
; Показать на строку раньше
;-----------------------------------------------------------------------------
ed_scroll_up:       call ed_cmp_hl_de
                    jz ed_show_page
                    call ed_prev_line
                    inx h
                    jmp ed_show_page

;-----------------------------------------------------------------------------
; Обнулить 63 байта ed_line
; Выход: DE = ed_line, A = 0.
;-----------------------------------------------------------------------------
ed_clear_line_buf:  push b
                    mvi b,63
                    lxi d,ed_line
                    push d
                    xra a
@loop:              stax d
                    inx d
                    dcr b
                    jnz @loop
                    pop d
                    pop b
                    ret

;-----------------------------------------------------------------------------
; Сдвинуть курсор (C), сохранить строку, строка экрана - 1
; Выход: DE - начало текста, HL - начало страницы, флаги - по номеру строки.
;-----------------------------------------------------------------------------
ed_leave_line_up:   call ed_putc
                    call ed_store_line
                    lxi h,ed_row
                    dcr m
                    lhld ed_text_ptr
                    xchg
                    lhld ed_page
                    ret

;-----------------------------------------------------------------------------
; АР2 и стрелка вверх: на 23 строки назад
;-----------------------------------------------------------------------------
ed_page_up:         call ed_store_line
                    lhld ed_page
                    mvi b,page_lines-1

;-----------------------------------------------------------------------------
; Назад на B строк от HL
;-----------------------------------------------------------------------------
ed_back_lines:      xchg
                    lhld ed_text_ptr
                    xchg
@loop:              call ed_cmp_hl_de
                    jz ed_show_page
                    dcx h
                    mov a,m
                    cpi cr
                    jnz @loop
                    dcr b
                    jnz @loop
                    inx h
                    jmp ed_show_page

;-----------------------------------------------------------------------------
; Клавиша HOME: курсор в начало страницы
;-----------------------------------------------------------------------------
ed_key_home:        call ed_leave_line_up
ed_home_or_scroll:  cm ed_scroll_up               ; M - выше страницы, сдвинуть её
                    xra a
                    sta ed_col
                    sta ed_row
                    call ed_home
                    lhld ed_page
                    jmp ed_load_line

;-----------------------------------------------------------------------------
; Вернуть ed_line в текст
; Если длина строки изменилась, текст после неё сдвигается.
; ed_old_len = 0FFh - текущей строки нет.
;-----------------------------------------------------------------------------
ed_store_line:      lda ed_old_len
                    ora a
                    rm
                    mov c,a
                    mvi b,0
                    lhld ed_cur_line
                    push h
                    dad b
                    jnz @skip                     ; флаги - ещё от ORA A
                    dcx h                         ; вставка новой строки: перед HL
@skip:              lda ed_new_len
                    sub c                         ; разница длин
                    mov e,a
                    mvi d,0
                    cm ed_text_shorter
                    cnz ed_text_longer
                    pop d
                    lxi h,ed_line
@loop:              mov a,m
                    stax d
                    cpi cr
                    rz
                    inx h
                    inx d
                    jmp @loop

;-----------------------------------------------------------------------------
; Строка стала короче: сдвинуть остаток текста вниз
; Вход: HL - конец старой строки, E - разница (отрицательная).
; Возвращается с Z, поэтому следующий CNZ не выполняется.
;-----------------------------------------------------------------------------
ed_text_shorter:    dcr d                         ; DE = разница со знаком
                    push h
                    dad d
                    mov b,h
                    mov c,l
                    lhld ed_text_end
                    push h
                    dad d
                    shld ed_text_end
                    pop d
                    pop h

;-----------------------------------------------------------------------------
; Копировать HL..DE в BC, адреса растут
;-----------------------------------------------------------------------------
ed_copy_up:         mov a,m
                    stax b
                    call ed_cmp_hl_de
                    rz
                    inx h
                    inx b
                    jmp ed_copy_up

;-----------------------------------------------------------------------------
; Строка стала длиннее: раздвинуть текст
;-----------------------------------------------------------------------------
ed_text_longer:     inx h
                    push h
                    lhld ed_text_end
                    push h
                    dad d
                    call ed_check_room            ; здесь B = 0
                    mov b,h
                    mov c,l
                    shld ed_text_end
                    pop h
                    pop d

;-----------------------------------------------------------------------------
; Копировать HL..DE в BC, адреса убывают
;-----------------------------------------------------------------------------
ed_copy_down:       mov a,m
                    stax b
                    call ed_cmp_hl_de
                    rz
                    dcx h
                    dcx b
                    jmp ed_copy_down

;-----------------------------------------------------------------------------
; Курсор вниз
;-----------------------------------------------------------------------------
ed_down:            call ed_putc
                    call ed_store_line
                    lhld ed_cur_line
                    lda ed_new_len
                    mov c,a
                    mvi b,0
                    dad b
                    mov d,h
                    mov e,l
                    inx h
                    mov a,m
                    inr a                         ; следующая строка есть?
                    jz ed_down_at_end
                    lxi h,ed_row
                    inr m
                    mov a,m
                    xchg
                    cpi page_lines                ; 24-я строка - прокрутить
                    jm ed_load_next
                    call ed_next_page_line
                    call ed_next_page_line        ; второй вызов ничего не меняет
                    jmp ed_show_page

;-----------------------------------------------------------------------------
; HL = вторая строка страницы
;-----------------------------------------------------------------------------
ed_next_page_line:  lhld ed_page
@loop:              mov a,m
                    sui cr
                    inx h
                    jnz @loop
                    ret

;-----------------------------------------------------------------------------
; АР2 и стрелка вниз: страница вперёд
;-----------------------------------------------------------------------------
ed_page_down:       call ed_store_line
                    lhld ed_page
                    mvi b,page_lines
@loop:              mov a,m
                    inr a
                    cz ed_beep                    ; конец текста - звонок
                    jz @end
                    dcr a
                    cpi cr
                    inx h
                    jnz @loop
                    dcr b
                    jnz @loop
@end:               dcx h
                    mvi b,2                       ; две строки прежней страницы
                    jmp ed_back_lines

;-----------------------------------------------------------------------------
; HL = конец текста (байт 0FFh)
;-----------------------------------------------------------------------------
ed_find_text_end:   lhld ed_text_ptr
@loop:              mov a,m
                    inr a
                    rz
                    mvi b,0
                    call ed_check_room
                    inx h
                    jmp @loop

;-----------------------------------------------------------------------------
; Есть ли место до стека
; Вход: HL - конец текста. Предел - SP - 63 + BC: при чтении с ленты BC - длина
; с инверсией, то есть отрицательная. В двух других вызовах C остаётся
; случайным, и запас от этого меньше 63 байтов.
; Если места нет - закончить текст здесь и сообщить об ошибке.
;-----------------------------------------------------------------------------
ed_check_room:      xchg
                    lxi h,-63                     ; 63 байта - запас стека
                    dad sp
                    dad b
                    xchg
                    call ed_cmp_hl_de
                    rc
                    mvi m,end_of_text
                    lxi d,ed_msg_no_room          ; «мало озу»
                    jmp ed_fatal

;-----------------------------------------------------------------------------
; АР2 D: удалить строки от отмеченной до текущей, не включая текущую
; Вторая АР2 D удаляет, СТР отменяет, выбирают стрелками и АР2 со стрелкой.
;-----------------------------------------------------------------------------
ed_cmd_delete:      call ed_need_line_start
                    lhld ed_page
                    shld ed_mark_page
                    lhld ed_cur_line
                    shld ed_mark_line
ed_mark_loop:       call ed_print_cursor_mark
                    call ed_getkey
                    jnz @no_ar2
                    cpi 'D'
                    jz ed_delete_block
                    cpi key_down
                    jz ed_mark_page_down
                    jmp ed_mark_bad
@no_ar2:            cpi key_clear
                    jz ed_redraw
                    sui key_up
                    jz ed_mark_up
                    dcr a
                    jz ed_mark_down
ed_mark_bad:        call ed_beep
                    jmp ed_mark_loop

;-----------------------------------------------------------------------------
; Удалить выбранные строки
;-----------------------------------------------------------------------------
ed_delete_block:    lhld ed_text_end
                    xchg
                    lhld ed_mark_page
                    shld ed_page
                    lhld ed_mark_line
                    mov b,h
                    mov c,l
                    lhld ed_cur_line
                    call ed_copy_up
                    mov h,b
                    mov l,c
                    shld ed_text_end
                    jmp ed_redraw

;-----------------------------------------------------------------------------
; Стрелка вниз при выборе блока
;-----------------------------------------------------------------------------
ed_mark_down:       call ed_at_text_end
                    jz ed_mark_bad
                    call ed_down
ed_mark_moved:      call ed_cr
                    jmp ed_mark_loop

;-----------------------------------------------------------------------------
; Страница вперёд при выборе блока
;-----------------------------------------------------------------------------
ed_mark_page_down:  call ed_at_text_end
                    jz ed_mark_bad
                    call ed_page_down
                    jmp ed_mark_moved

;-----------------------------------------------------------------------------
; Z, если за текущей строкой конец текста
;-----------------------------------------------------------------------------
ed_at_text_end:     push h
                    lhld ed_cur_line
                    lda ed_new_len
                    mov e,a
                    mvi d,0
                    dad d
                    inx h
                    mov a,m
                    inr a
                    pop h
                    ret

;-----------------------------------------------------------------------------
; Стрелка вверх при выборе блока
; C при входе в ed_key_home и ed_up - код клавиши, он же движение курсора.
;-----------------------------------------------------------------------------
ed_mark_up:         lhld ed_cur_line
                    xchg
                    lhld ed_mark_line
                    call ed_cmp_hl_de
                    jz ed_mark_bad                ; выше начала блока нельзя
                    lda ed_row
                    ora a
                    jnz @skip
                    call ed_key_home
                    jmp ed_mark_loop
@skip:              call ed_up
                    jmp ed_mark_loop

;-----------------------------------------------------------------------------
; Вставить пробел под курсором
; Служит и командой (F4), и режимом вставки.
;-----------------------------------------------------------------------------
ed_insert_char:     mov a,m
                    ora a
                    jz ed_beep
                    lxi d,ed_new_len
                    ldax d
                    inr a
                    cpi max_col
                    jnc ed_beep
                    stax d
                    push h
                    call ed_find_eol              ; конец строки
                    inx h
                    mov b,h
                    mov c,l
                    pop d
                    dcx h
                    call ed_copy_down
                    mvi m,' '

;-----------------------------------------------------------------------------
; Перепечатать конец строки и вернуть курсор
; ed_find_eol записал вместо ВК ноль, поэтому строка печатается целиком.
;-----------------------------------------------------------------------------
ed_reprint_tail:    call ed_puts
                    mvi m,cr
                    mvi c,'*'
                    call ed_putc
                    mvi c,' '
                    call ed_putc
                    call ed_bs
                    call ed_cr
                    lda ed_col
                    mov b,a
                    mvi c,key_right
                    mvi a,1
                    xchg
                    jmp ed_move_cursor

;-----------------------------------------------------------------------------
; ПС и ВК
;-----------------------------------------------------------------------------
ed_crlf:            mvi c,lf
                    call ed_putc
ed_cr:              mvi c,cr
                    jmp ed_putc

;-----------------------------------------------------------------------------
; Удалить символ под курсором
;-----------------------------------------------------------------------------
ed_delete_char:     call ed_check_eol
                    lxi d,ed_new_len
                    ldax d
                    dcr a
                    stax d
                    push h
                    push h
                    push h
                    call ed_find_eol
                    xchg
                    pop b
                    pop h
                    inx h
                    call ed_copy_up
                    pop d
                    mov h,d
                    mov l,e
                    jmp ed_reprint_tail

;-----------------------------------------------------------------------------
; HL = адрес конца строки; вместо ВК там теперь 0
;-----------------------------------------------------------------------------
ed_find_eol:        mov a,m
                    sui cr
                    inx h
                    jnz ed_find_eol
                    dcx h
                    mov m,a
                    ret

;-----------------------------------------------------------------------------
; АР2 A: вставка строк перед текущей
;-----------------------------------------------------------------------------
ed_cmd_append:      call ed_need_line_start
                    call ed_store_line
ed_append_lines:    call ed_open_screen
ed_append_loop:     xra a
                    sta ed_old_len                ; вставить: старая длина 0
                    call ed_input_line
                    jc ed_redraw                  ; СТР - конец вставки
                    call ed_store_line
                    lda ed_new_len
                    mov e,a
                    mvi d,0
                    lhld ed_cur_line
                    dad d
                    shld ed_cur_line
                    jmp ed_append_loop

;-----------------------------------------------------------------------------
; Если курсор не в начале строки, прекратить команду
;-----------------------------------------------------------------------------
ed_need_line_start: lda ed_col
                    ora a
                    rz
                    jmp ed_abort

;-----------------------------------------------------------------------------
; Очистить экран ниже текущей строки и вернуть курсор
;-----------------------------------------------------------------------------
ed_open_screen:     call ed_cr
ed_clear_below:     lda ed_row
                    push psw
                    mov b,a
                    mvi a,page_lines
                    sub b
                    lxi b,64*256+' '
                    call ed_move_cursor
                    call ed_home
                    pop psw
                    lxi b,1*256+key_down
                    jmp ed_move_cursor

;-----------------------------------------------------------------------------
; Стрелка вниз на последней строке: начать вставку
;-----------------------------------------------------------------------------
ed_down_at_end:     mvi c,key_up
                    call ed_putc
                    jmp ed_append_lines

;-----------------------------------------------------------------------------
; АР2 N: вопрос «NEW?» и новый текст
;-----------------------------------------------------------------------------
ed_cmd_new:         call ed_store_line
                    lxi h,ed_msg_new              ; «NEW?»
                    call ed_puts
                    call ed_getkey
                    sui 'Y'
                    jnz start                     ; не «Y»: оставить текст
                    mvi c,key_clear
                    call ed_putc
                    lhld ed_text_ptr
                    shld ed_cur_line
                    mvi m,cr
                    inx h
                    shld ed_text_end
                    mvi m,end_of_text
                    jmp ed_append_loop

;-----------------------------------------------------------------------------
; АР2 \: ввести символ псевдографики
; Коды из ed_no_graphics не принимаются, СТР отменяет.
;-----------------------------------------------------------------------------
ed_cmd_graphics:    lda ed_old_len
                    ora a
                    rm
                    call ed_check_eol
                    call ed_print_cursor_mark
@loop:              call ed_getkey
                    ora a
                    jz @bad
                    cpi key_clear
                    jz @cancel
                    lxi d,ed_no_graphics
@loop2:             ldax d
                    cmp c
                    jz @bad
                    ora a
                    inx d
                    jnz @loop2
                    mov m,c
@cancel:            mov c,m
                    jmp ed_put_char
@bad:               call ed_beep
                    jmp @loop

;-----------------------------------------------------------------------------
; АР2 O: запись текста на ленту
; Ракорд, 4 синхробайта, имя, нули, E6h, длина, текст, сумма.
;-----------------------------------------------------------------------------
ed_cmd_save:        call ed_ask_name
                    xchg
                    lhld ed_text_ptr
                    call ed_text_sum
                    push b
                    push d
                    call ed_leader
                    xthl
                    xchg
                    lxi h,ed_line
                    call ed_save_name
                    call ed_zeros
                    pop d
ed_neg_text_start   equ $+1                       ; адрес начала текста с обратным знаком
                    lxi h,10000h-text_start
                    dad d
                    mvi a,0E6h
                    call ed_tape_out
                    mov a,l
                    cma
                    call ed_tape_out
                    mov a,h
                    cma
                    lhld ed_text_ptr
                    call ed_save_bytes
                    pop b
                    mov a,c
                    call ed_tape_out
                    mov a,b
                    call ed_tape_out
                    call ed_screen_on
                    jmp start

;-----------------------------------------------------------------------------
; Спросить имя файла
; Вход: B - режим чтения (0 - заменить, 1 - добавить, 0FFh - сверить).
;-----------------------------------------------------------------------------
ed_ask_name:        push b
                    call ed_ask
                    lxi h,ed_msg_file             ; «файл»
                    call ed_puts
                    mvi a,'?'
                    call ed_ask_char
                    pop b
                    mov a,b
                    sta ed_load_mode
                    call ed_input_line
                    jc start
                    jmp ed_find_eol

;-----------------------------------------------------------------------------
; Ракорд: 256 байтов, по 64 байта 55h и 00h
;-----------------------------------------------------------------------------
ed_leader:          mvi d,4
                    xra a
@loop:              mvi e,40h
                    xri 55h
                    call ed_write_e
                    dcr d
                    jnz @loop
                    ret

;-----------------------------------------------------------------------------
; BC = сумма байтов текста от HL
; Выход: HL - конец текста.
;-----------------------------------------------------------------------------
ed_text_sum:        lxi b,0
@loop:              mov a,m
                    ora a
                    rm                            ; байт с битом 7 - конец текста
                    add c
                    mov c,a
                    mvi a,0
                    adc b
                    mov b,a
                    inx h
                    jmp @loop

;-----------------------------------------------------------------------------
; Записать 512 нулей
;-----------------------------------------------------------------------------
ed_zeros:           call ed_zeros256
ed_zeros256:        xra a
                    mov e,a
ed_write_e:         call ed_tape_out
                    dcr e
                    jnz ed_write_e
                    ret

;-----------------------------------------------------------------------------
; Четыре E6h и имя
;-----------------------------------------------------------------------------
ed_save_name:       mvi a,0E6h
                    mvi b,4
@loop:              call ed_tape_out
                    dcr b
                    jnz @loop
ed_save_bytes:      call ed_tape_out              ; байт A, затем HL..DE
                    call ed_cmp_hl_de
                    mov a,m
                    inx h
                    jnz ed_save_bytes
                    jmp ed_tape_out

;-----------------------------------------------------------------------------
; АР2 I: чтение текста с ленты
;-----------------------------------------------------------------------------
ed_cmd_load:        mvi b,0
ed_load:            call ed_ask_name
                    call ed_open_file
                    push h
@loop:              call ed_read_byte
                    mov b,a
                    lda ed_load_mode
                    inr a
                    jnz @skip
                    mov a,b
                    cmp m                         ; сверка: только сравнить
                    jnz ed_load_error
@skip:              mov m,b
                    inr b
                    inx h
                    jnz @loop
                    dcx h
                    mvi a,8
                    call ed_read_word_next
                    pop h
                    push b
                    call ed_text_sum
                    xthl
                    mov d,b
                    mov e,c
                    call ed_cmp_hl_de

;-----------------------------------------------------------------------------
; Конец чтения
; NZ - ошибка. При Z запомнить новый конец текста.
;-----------------------------------------------------------------------------
ed_load_error:      call ed_screen_on
                    lxi h,ed_msg_error            ; «ошибка:»
                    jnz ed_fatal_puts
                    pop h
                    shld ed_text_end
ed_cmd_begin:       lhld ed_text_ptr              ; она же АР2 B: показать начало текста
                    shld ed_page
                    jmp ed_redraw

;-----------------------------------------------------------------------------
; Найти на ленте файл и сравнить имя
; Выход: Z - имя совпало или не задано. Достаточно начала имени.
;-----------------------------------------------------------------------------
ed_read_name:       lxi h,ed_name
                    call ed_wait_sync
@loop:              call ed_read_byte
                    mov m,a
                    ora a
                    jz @end
                    inx h
                    jmp @loop
@end:               call ed_screen_on
                    lxi h,ed_msg_file             ; «файл»
                    call ed_puts
                    mvi a,':'
                    call ed_ask_char
                    lxi h,ed_name
                    push h
                    call ed_puts
                    call ed_delay
                    pop h
                    lxi d,ed_line
@loop2:             ldax d
                    ora a
                    rz
                    cmp m
                    inx h
                    inx d
                    jz @loop2
                    ret

;-----------------------------------------------------------------------------
; Пауза
;-----------------------------------------------------------------------------
ed_delay:           lxi d,0
                    lxi h,0
@loop:              dcx h
                    call ed_cmp_hl_de
                    rz
                    jmp @loop

;-----------------------------------------------------------------------------
; Прочитать слово: C, потом B
;-----------------------------------------------------------------------------
ed_read_word:       mvi a,0FFh
ed_read_word_next:  call ed_tape_in
                    mov c,a
                    call ed_read_byte
                    mov b,a
                    ret

;-----------------------------------------------------------------------------
; Ждать четыре E6h подряд
;-----------------------------------------------------------------------------
ed_wait_sync:       mvi b,4
                    mvi a,0FFh
@loop:              call ed_tape_in
                    cpi 0E6h
                    jnz ed_wait_sync
                    dcr b
                    mvi a,8
                    jnz @loop
                    ret

;-----------------------------------------------------------------------------
; Байт с ленты без поиска синхробайта
;-----------------------------------------------------------------------------
ed_read_byte:       mvi a,8
                    jmp ed_tape_in

;-----------------------------------------------------------------------------
; Найти файл и место для него
; Выход: HL - куда читать. BC - длина с инверсией, как на ленте.
;-----------------------------------------------------------------------------
ed_open_file:       call ed_read_name
                    jnz ed_open_file
                    call ed_read_word
                    lhld ed_text_ptr
                    lda ed_load_mode
                    dcr a
                    jm @skip
                    lhld ed_text_end              ; режим 1: дописать в конец
@skip:              jmp ed_check_room

;-----------------------------------------------------------------------------
; АР2 V: сверить текст с лентой
;-----------------------------------------------------------------------------
ed_cmd_verify:      mvi b,0FFh
                    jmp ed_load

;-----------------------------------------------------------------------------
; АР2 M: дописать текст с ленты
;-----------------------------------------------------------------------------
ed_cmd_merge:       mvi b,1
                    jmp ed_load

;-----------------------------------------------------------------------------
; АР2 R: повторить поиск со второй строки страницы
;-----------------------------------------------------------------------------
ed_cmd_next:        call ed_store_line
                    call ed_next_page_line
                    mov a,m
                    inr a
                    jz ed_find_fail
                    lxi b,ed_pattern
                    jmp ed_find

;-----------------------------------------------------------------------------
; АР2 E: показать конец текста
;-----------------------------------------------------------------------------
ed_cmd_end:         lhld ed_text_end
                    shld ed_page
                    jmp ed_page_up

;-----------------------------------------------------------------------------
; Клавиша СТР: в ассемблер
; Текущая строка в текст не записывается.
;-----------------------------------------------------------------------------
ed_run:             mvi c,key_clear
                    call ed_putc
                    jmp assembler

;-----------------------------------------------------------------------------
; АР2 F2 - выключить вставку (код 1), АР2 F4 - включить (код 3)
;-----------------------------------------------------------------------------
ed_set_insert:      mov a,c
                    sta ed_insert_mode
                    ret

ed_msg_error:       db "\r\n"
                    db "o{ibka:",0                ; ошибка:
ed_msg_long:        db "dlinnaq stroka",0         ; длинная строка
ed_msg_no_room:     db "malo ozu",0               ; мало озу
ed_msg_new:         db 1Fh,"NEW?",0
ed_msg_file:        db "\r\n"
                    db "fajl",0                   ; файл
ed_msg_title:       db "\r\n"
                    db "ED.*mikron*\r\n*",0       ; ED.*МИКРОН*

;-----------------------------------------------------------------------------
; Коды, которые нельзя вставить командой АР2 \
;-----------------------------------------------------------------------------
ed_no_graphics:     db key_left,lf,key_home,cr,key_right,key_up,key_down,0

;-----------------------------------------------------------------------------
; Клавиши редактора: код, адрес
;-----------------------------------------------------------------------------
ed_keys:            db key_f2                     ; F2, УС+А
                    dw ed_delete_char
                    db key_f4                     ; F4, УС+С
                    dw ed_insert_char
                    db key_left                   ; стрелка влево
                    dw ed_left
                    db key_right                  ; стрелка вправо
                    dw ed_right
                    db key_up                     ; стрелка вверх
                    dw ed_up
                    db key_down                   ; стрелка вниз
                    dw ed_down
                    db key_home                   ; HOME
                    dw ed_key_home
                    db key_clear                  ; СТР
                    dw ed_run
                    db key_break                  ; УС+Е
                    dw ed_exit
                    db 0

;-----------------------------------------------------------------------------
; Команды после АР2: код, адрес
;-----------------------------------------------------------------------------
ed_commands:        db 'L'
                    dw ed_cmd_find
                    db 'D'
                    dw ed_cmd_delete
                    db 'A'
                    dw ed_cmd_append
                    db 'N'
                    dw ed_cmd_new
                    db '\\'
                    dw ed_cmd_graphics
                    db 'O'
                    dw ed_cmd_save
                    db 'I'
                    dw ed_cmd_load
                    db 'V'
                    dw ed_cmd_verify
                    db 'M'
                    dw ed_cmd_merge
                    db 'R'
                    dw ed_cmd_next
                    db 'B'
                    dw ed_cmd_begin
                    db 'E'
                    dw ed_cmd_end
                    db key_down                   ; стрелка вниз
                    dw ed_page_down
                    db key_up                     ; стрелка вверх
                    dw ed_page_up
                    db key_f2                     ; F2, УС+А
                    dw ed_set_insert
                    db key_f4                     ; F4, УС+С
                    dw ed_set_insert
                    db 0
                    ds 2                          ; не используется
