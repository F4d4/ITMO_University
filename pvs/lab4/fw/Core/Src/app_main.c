#include "FreeRTOS.h"
#include "task.h"

#include "app_main.h"
#include "accel.h"
#include "app_config.h"
#include "app_state.h"
#include "board.h"
#include "console.h"
#include "control_task.h"
#include "display_task.h"
#include "i2c_bus.h"
#include "i2c_sched.h"
#include "keypad.h"
#include "led.h"
#include "main.h"
#include "oled.h"
#include "serial.h"
#include "telemetry_task.h"

/*
 * Верхний уровень программы "Уровень" на FreeRTOS.
 *
 * Задачи (приоритеты в app_config.h):
 *   display   - рисует кадр, как только дисплей принял предыдущий;
 *   control   - команды с ПК и нажатия клавиатуры, меняет тип указателя;
 *   telemetry - раз в 50 мс отправляет показания на ПК.
 *
 * Прерывания:
 *   I2C    - ведёт транзакции шины (выше ОС, к ней не обращается);
 *   TIM6   - такт расписания I2C; здесь же события устройств, отмеченные
 *            в прерывании I2C, передаются задачам (app_sched_tick);
 *   USART6 - приём и передача байтов, будит задачу управления.
 */

_Static_assert(I2C_IRQ_PRIORITY < configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY,
               "прерывание I2C должно быть выше ОС: критические секции ОС не должны его задерживать");
_Static_assert(SERIAL_IRQ_PRIORITY >= configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY,
               "прерывание UART вызывает функции ОС ...FromISR");
_Static_assert(SCHED_IRQ_PRIORITY >= configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY,
               "прерывание таймера расписания вызывает функции ОС ...FromISR");

/* Конец такта расписания I2C: прерывание TIM6 */
static void app_sched_tick(void)
{
    if (oled_take_frame_sent()) {
        display_task_frame_sent_from_isr();
    }
    if (keypad_has_events()) {
        control_task_wake_from_isr();
    }
}

void app_main(void)
{
    control_init_result_t init;

    board_init();
    led_init();

    /*
     * Начальная инициализация устройств - по опросу, прерывания I2C ещё
     * запрещены. Она идёт до первого обращения к ОС: после него и до запуска
     * планировщика ОС держит замаскированными прерывания 5..15, в том числе
     * SysTick, и паузы HAL_Delay остановились бы.
     */
    i2c_bus_init();
    init.oled   = oled_init();
    init.accel  = accel_init();
    init.keypad = keypad_init();

    app_state_init();
    console_init();
    if (init.oled) {
        display_task_create();
    }
    control_task_create(&init);
    telemetry_task_create();

    /* Источники прерываний запускаются после создания задач: обработчики будят задачи */
    serial_init(control_task_wake_from_isr);
    i2c_bus_start_async();
    i2c_sched_start(app_sched_tick);

    vTaskStartScheduler();

    /* Память ОС выделена статически, планировщику нечего не хватить: сюда управление не приходит */
    Error_Handler();
}
