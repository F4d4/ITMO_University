#ifndef CONTROL_TASK_H
#define CONTROL_TASK_H

#include <stdbool.h>

/*
 * Задача управления: команды клиентской программы и нажатия клавиатуры
 * стенда. Единственная задача, которая меняет состояние программы
 * (app_state), и единственный читатель принятых по UART байтов.
 */

/* Итоги начальной инициализации устройств: о неответивших задача сообщает на ПК при запуске */
typedef struct {
    bool oled;
    bool accel;
    bool keypad;
} control_init_result_t;

/* До запуска планировщика */
void control_task_create(const control_init_result_t *init);

/*
 * Разбудить задачу: принят байт или есть нажатие. Вызывается из
 * прерывания с приоритетом, допускающим ...FromISR.
 */
void control_task_wake_from_isr(void);

#endif /* CONTROL_TASK_H */
