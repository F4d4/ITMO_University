#include "FreeRTOS.h"
#include "task.h"

#include "app_state.h"

static app_state_t b_state;

void app_state_init(void)
{
    b_state.mode     = LEVEL_MODE_HORIZON;
    b_state.last_key = 0u;
}

void app_state_set_mode(level_mode_t mode)
{
    taskENTER_CRITICAL();
    b_state.mode = mode;
    taskEXIT_CRITICAL();
}

void app_state_set_last_key(uint8_t code)
{
    taskENTER_CRITICAL();
    b_state.last_key = code;
    taskEXIT_CRITICAL();
}

void app_state_get(app_state_t *out)
{
    taskENTER_CRITICAL();
    *out = b_state;
    taskEXIT_CRITICAL();
}

level_mode_t app_state_mode(void)
{
    app_state_t s;

    app_state_get(&s);
    return s.mode;
}
