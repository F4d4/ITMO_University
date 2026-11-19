#ifndef APP_STATE_H
#define APP_STATE_H

#include <stdint.h>

#include "level.h"

/*
 * Состояние программы, общее для задач: тип указателя и последняя нажатая
 * кнопка. Меняет его только задача управления, читают задачи дисплея и
 * телеметрии. Чтение и запись - в критической секции ОС, поэтому читатель
 * всегда получает согласованную пару значений.
 */

typedef struct {
    level_mode_t mode;
    uint8_t      last_key;   /* 0 - кнопки ещё не нажимали */
} app_state_t;

/* Начальное состояние: горизонт, кнопок не было; до запуска планировщика */
void         app_state_init(void);

void         app_state_set_mode(level_mode_t mode);
void         app_state_set_last_key(uint8_t code);

void         app_state_get(app_state_t *out);
level_mode_t app_state_mode(void);

#endif /* APP_STATE_H */
