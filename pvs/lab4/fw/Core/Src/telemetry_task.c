#include "FreeRTOS.h"
#include "task.h"

#include "telemetry_task.h"
#include "app_config.h"
#include "app_state.h"
#include "level.h"
#include "proto.h"

/*
 * Периодическая задача. xTaskDelayUntil отсчитывает период от момента
 * предыдущего пробуждения, а не от конца работы, поэтому отчёты идут
 * ровно раз в ACC_REPORT_PERIOD_MS и задержки не накапливаются.
 */

static StaticTask_t b_tcb;
static StackType_t  b_stack[TELEMETRY_TASK_STACK];

static void telemetry_task(void *arg)
{
    TickType_t wake = xTaskGetTickCount();

    (void)arg;

    for (;;) {
        (void)xTaskDelayUntil(&wake, pdMS_TO_TICKS(ACC_REPORT_PERIOD_MS));

        level_view_t v;

        level_current(&v);
        proto_send_acc(&v, app_state_mode());
    }
}

void telemetry_task_create(void)
{
    (void)xTaskCreateStatic(telemetry_task, "telemetry", TELEMETRY_TASK_STACK, NULL,
                            TELEMETRY_TASK_PRIORITY, b_stack, &b_tcb);
}
