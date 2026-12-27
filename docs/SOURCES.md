# Источники

| Источник | Для чего |
| --- | --- |
| [ASM_ED.RKR](https://rk86.ru/catalog#ASM_ED.RKR), ASM-ED.RK, EDMASM.PKI в каталоге rk86.ru | сами программы |
| [«Редактор и Ассемблер», «Радио» № 7, 1987](https://articles.rk86.ru/a/1987-07-redaktor-i-assembler/) | описание, адреса ячеек |
| [«Программа-модификатор», «Радио» № 8, 1987](https://articles.rk86.ru/a/1987-08-programma-modifikator/) | `original/modifier.bin`, таблица адресов |
| [«Дизассемблер», «Радио» № 3, 1988](https://articles.rk86.ru/a/1988-03-dizassembler/) | чем отличается второй редактор |
| [«Ассемблер: новые возможности», «Радио» № 5, 1993](https://articles.rk86.ru/a/1993-05-assembler-novye-vozmozhnosti/) | ошибки ассемблера |
| [«Немного о программировании», «Радио» № 4, 1987](https://articles.rk86.ru/a/1987-04-nemnogo-o-programmirovanii/) | программа «Питон» на ассемблере |
| [«Программное обеспечение», «Радио» № 8, 1986](https://articles.rk86.ru/a/1986-08-programmnoe-obespechenie/) | упоминание редактора |
| [Комментарии С. Попова на Хабре](https://habr.com/ru/users/SNPopov/comments/) | на чём писали программы для РК |
| [rk86-c](https://github.com/begoon/rk86-c) | разбор того же ассемблера в составе BEST-C |
| [IMSAI SCS-1](https://github.com/freecores/cpu8080/blob/master/project/scs1.asm) | для сравнения |
| [ALS-8](https://github.com/udo-munk/z80pack/blob/master/altairsim/roms/als8-rom.asm), дизассемблировал Б. Уотцман | для сравнения |
| [CP/M 2.2](https://github.com/ogdenpm/intel80tools/tree/master/cpmsrc/cpm_2.2) | для сравнения: `as*.asm`, `ddt1asm.asm` |

Чужие тексты сюда не скопированы. Чтобы повторить сравнение:

```
python3 tools/roots.py --control scs1.asm als8-rom.asm as*.asm ddt1asm.asm
python3 tools/roots.py rk86-js/static/files
```

## Чего найти не удалось

- Таблиц 5 и 6 из статьи 1987 года, то есть напечатанных кодов и контрольных
  сумм. На emuverse.ru их нет, retro.h1.ru не отвечает.
- Исходного текста авторов и их воспоминаний о пакете.

## Как получен текст

Ассемблер взят из [rk86-c](https://github.com/begoon/rk86-c), места, которые
изменил автор BEST-C, восстановлены по `ASM_ED.RKR`. Редактор разобран
трассировкой от точки входа и таблиц команд. Имена, где подпрограмма
та же, что во втором редакторе, взяты из его разбора. Назначение подпрограмм
определено чтением кода и проверено запуском. Имена меток и переменных
не авторские.
