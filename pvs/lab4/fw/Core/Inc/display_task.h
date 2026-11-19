#ifndef DISPLAY_TASK_H
#define DISPLAY_TASK_H

#include <stdint.h>

/*
 * Задача обновления дисплея: рисует кадр, как только дисплей принял
 * предыдущий. В правом верхнем углу кадра - его номер 0..99 по кругу.
 */

/* Частота кадров, для проверки отладчиком (tools/peek.sh display_stats 3) */
typedef struct {
    uint32_t frames;    /* всего кадров с запуска */
    uint32_t fps;       /* кадров в секунду за последнее окно (не короче секунды) */
    uint32_t fps_min;   /* наименьшее значение fps с запуска */
} display_stats_t;

extern volatile display_stats_t display_stats;

/* До запуска планировщика */
void display_task_create(void);

/* Дисплей принял кадр целиком; вызывается из прерывания с приоритетом, допускающим ...FromISR */
void display_task_frame_sent_from_isr(void);

#endif /* DISPLAY_TASK_H */
