#ifndef FONT3X5_H
#define FONT3X5_H

#include <stdint.h>

/* Мелкий шрифт 3 x 5, только цифры '0'..'9'; в строке старший из трёх битов - левая точка */
#define FONT3X5_ROWS  5

extern const uint8_t font3x5_digits[10][FONT3X5_ROWS];

#endif /* FONT3X5_H */
