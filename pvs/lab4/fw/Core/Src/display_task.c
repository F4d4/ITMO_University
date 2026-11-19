#include <stdbool.h>
#include <stdio.h>

#include "FreeRTOS.h"
#include "task.h"

#include "display_task.h"
#include "app_config.h"
#include "app_state.h"
#include "gfx.h"
#include "level.h"
#include "oled.h"

/*
 * Кадр рисуется в буфере gfx и отдаётся драйверу дисплея, после чего задача
 * спит, пока дисплей не примет его целиком. Передачу ведёт расписание I2C
 * в прерываниях; о её окончании задачу будит уведомление из прерывания
 * таймера расписания. Так кадры идут один за другим с частотой, которую
 * позволяет шина, а пока кадр передаётся, процессор свободен для других
 * задач. У задачи наивысший приоритет: готовый к отправке кадр никто не
 * задерживает, и изображение не подвисает, что бы ни делали другие задачи.
 */

#define STATS_WINDOW_MS  1000u

volatile display_stats_t display_stats = { .fps_min = UINT32_MAX };

static StaticTask_t b_tcb;
static StackType_t  b_stack[DISPLAY_TASK_STACK];
static TaskHandle_t b_task;

static TickType_t   b_window_start;
static uint32_t     b_window_frames;

static void display_draw(uint32_t frame_no)
{
    app_state_t  st;
    level_view_t v;
    char         num[4];

    app_state_get(&st);
    level_current(&v);
    level_render(&v, st.mode, st.last_key);

    /* Номер кадра - в правом верхнем углу, в одной точке от края */
    const int len = snprintf(num, sizeof(num), "%u", (unsigned)frame_no);

    gfx_digits_small(GFX_WIDTH - len * GFX_SMALL_CHAR_W, 0, num);
}

static void display_count_frame(void)
{
    const TickType_t now     = xTaskGetTickCount();
    const TickType_t elapsed = now - b_window_start;

    display_stats.frames++;
    b_window_frames++;

    if (elapsed < pdMS_TO_TICKS(STATS_WINDOW_MS)) {
        return;
    }

    const uint32_t fps = b_window_frames * configTICK_RATE_HZ / elapsed;

    display_stats.fps = fps;
    if (fps < display_stats.fps_min) {
        display_stats.fps_min = fps;
    }
    b_window_start  = now;
    b_window_frames = 0u;
}

static void display_task(void *arg)
{
    uint32_t frame_no = 0u;

    (void)arg;
    b_window_start = xTaskGetTickCount();

    for (;;) {
        display_draw(frame_no);

        /* Сюда задача попадает, только когда дисплей свободен: при запуске или по уведомлению */
        const bool accepted = oled_submit(gfx_frame());

        configASSERT(accepted);

        frame_no = (frame_no + 1u) % FRAME_COUNTER_MOD;
        display_count_frame();

        (void)ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
    }
}

void display_task_create(void)
{
    b_task = xTaskCreateStatic(display_task, "display", DISPLAY_TASK_STACK, NULL,
                               DISPLAY_TASK_PRIORITY, b_stack, &b_tcb);
}

void display_task_frame_sent_from_isr(void)
{
    BaseType_t woken = pdFALSE;

    vTaskNotifyGiveFromISR(b_task, &woken);
    portYIELD_FROM_ISR(woken);
}
