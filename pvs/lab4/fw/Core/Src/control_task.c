#include <stdint.h>

#include "FreeRTOS.h"
#include "task.h"

#include "control_task.h"
#include "app_config.h"
#include "app_state.h"
#include "console.h"
#include "keypad.h"
#include "proto.h"

/*
 * Задача спит, пока её не разбудит прерывание UART (принят байт) или такт
 * расписания I2C (клавиатура зафиксировала нажатие). Проснувшись, она
 * разбирает все накопившиеся строки и нажатия. События, пришедшие во время
 * обработки, снова взводят уведомление, поэтому ни одно не теряется.
 */

/* Кнопки клавиатуры, выбирающие тип указателя */
#define KEY_MODE_HORIZON  1u
#define KEY_MODE_ARROW    2u

static StaticTask_t           b_tcb;
static StackType_t            b_stack[CONTROL_TASK_STACK];
static TaskHandle_t           b_task;
static control_init_result_t  b_init;

static void control_handle_command(proto_cmd_t cmd)
{
    switch (cmd) {
    case PROTO_CMD_PING:
        proto_send_pong();
        break;
    case PROTO_CMD_MODE_HORIZON:
        app_state_set_mode(LEVEL_MODE_HORIZON);
        proto_send_mode_ok(LEVEL_MODE_HORIZON);
        break;
    case PROTO_CMD_MODE_ARROW:
        app_state_set_mode(LEVEL_MODE_ARROW);
        proto_send_mode_ok(LEVEL_MODE_ARROW);
        break;
    case PROTO_CMD_INVALID:
        proto_send_error();
        break;
    case PROTO_CMD_NONE:
    default:
        break;
    }
}

static void control_handle_key(uint8_t code)
{
    app_state_set_last_key(code);
    proto_send_key(code);

    if (code == KEY_MODE_HORIZON) {
        app_state_set_mode(LEVEL_MODE_HORIZON);
    } else if (code == KEY_MODE_ARROW) {
        app_state_set_mode(LEVEL_MODE_ARROW);
    }
}

static void control_report_init(void)
{
    if (!b_init.oled) {
        (void)console_message("ERR INIT OLED");
    }
    if (!b_init.accel) {
        (void)console_message("ERR INIT ACCEL");
    }
    if (!b_init.keypad) {
        (void)console_message("ERR INIT KEYPAD");
    }
}

static void control_task(void *arg)
{
    (void)arg;
    control_report_init();

    for (;;) {
        (void)ulTaskNotifyTake(pdTRUE, portMAX_DELAY);

        proto_cmd_t cmd;

        while ((cmd = proto_poll()) != PROTO_CMD_NONE) {
            control_handle_command(cmd);
        }

        uint8_t code;

        while (keypad_pop(&code)) {
            control_handle_key(code);
        }
    }
}

void control_task_create(const control_init_result_t *init)
{
    b_init = *init;
    b_task = xTaskCreateStatic(control_task, "control", CONTROL_TASK_STACK, NULL,
                               CONTROL_TASK_PRIORITY, b_stack, &b_tcb);
}

void control_task_wake_from_isr(void)
{
    BaseType_t woken = pdFALSE;

    vTaskNotifyGiveFromISR(b_task, &woken);
    portYIELD_FROM_ISR(woken);
}
