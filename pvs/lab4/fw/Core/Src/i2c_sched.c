#include <stdbool.h>

#include "i2c_sched.h"
#include "accel.h"
#include "app_config.h"
#include "board.h"
#include "board_pins.h"
#include "i2c_bus.h"
#include "keypad.h"
#include "main.h"
#include "oled.h"
#include "stm32f4xx_hal.h"

/*
 * Цикл расписания - 20 тактов по 1 мс (20 мс):
 *
 *   такт   0  1  2 ...  9 10 11 ... 19
 *          A  K  D ...  D  K  D ...  D
 *
 *   A - акселерометр: чтение шести байтов ускорений, 50 раз в секунду
 *       (около 0,25 мс);
 *   K - клавиатура: чтение столбцов строки, выбранной в прошлом такте K,
 *       и выбор следующей строки - пакет из двух транзакций (около 0,2 мс).
 *       Строка читается через 9-10 мс после выбора, когда уровни на
 *       столбцах установились; вся матрица (4 строки) - за 40 мс;
 *   D - дисплей: команда установки адреса видеопамяти или очередная часть
 *       кадра (OLED_CHUNK_BYTES байт, около 0,8 мс). Кадр - 1 + 1024 / 32 =
 *       33 транзакции, то есть 33 такта D; в цикле их 17, поэтому кадр
 *       передаётся примерно за 39 мс. Ещё один такт уходит на то, чтобы
 *       задача нарисовала следующий кадр: около 25 кадров в секунду. Если
 *       нового кадра нет, такт D простаивает.
 *
 * Каждая транзакция (и пакет клавиатуры) укладывается в свой такт.
 */
typedef enum {
    SLOT_KEYPAD = 0,
    SLOT_ACCEL,
    SLOT_OLED
} sched_slot_t;

#define K SLOT_KEYPAD
#define A SLOT_ACCEL
#define D SLOT_OLED

static const uint8_t k_schedule[] = {
    A, K, D, D, D, D, D, D, D, D, K, D, D, D, D, D, D, D, D, D
};

#undef K
#undef A
#undef D

#define SCHED_LEN  (sizeof(k_schedule) / sizeof(k_schedule[0]))

static TIM_HandleTypeDef b_htim;
static uint32_t          b_pos;
static i2c_sched_hook_t  b_hook;

volatile i2c_sched_stats_t i2c_sched_stats;

static bool i2c_sched_txn_for(sched_slot_t slot, i2c_txn_t *t)
{
    switch (slot) {
    case SLOT_KEYPAD: return keypad_next_txn(t);
    case SLOT_ACCEL:  return accel_next_txn(t);
    case SLOT_OLED:   return oled_next_txn(t);
    default:          return false;
    }
}

/* Один такт расписания; выполняется в прерывании таймера */
static void i2c_sched_tick(void)
{
    const sched_slot_t slot = (sched_slot_t)k_schedule[b_pos];

    b_pos = (b_pos + 1u < SCHED_LEN) ? (b_pos + 1u) : 0u;
    i2c_sched_stats.ticks++;

    i2c_bus_watchdog(HAL_GetTick());
    if (i2c_bus_busy()) {
        i2c_sched_stats.busy_skips++;
        return;
    }

    i2c_txn_t t;

    if (i2c_sched_txn_for(slot, &t)) {
        (void)i2c_bus_submit(&t);
    }
}

/* Такт: обмен по расписанию, затем обработчик программы */
static void i2c_sched_isr(void)
{
    i2c_sched_tick();
    b_hook();
}

void i2c_sched_start(i2c_sched_hook_t hook)
{
    const uint32_t clk_hz = board_sched_tim_clock_hz();

    board_sched_tim_clk_enable();

    /* Счётчик тактируется частотой 1 МГц, переполнение - раз в SCHED_TICK_US */
    b_htim.Instance               = board_sched_tim_regs();
    b_htim.Init.Prescaler         = clk_hz / 1000000u - 1u;
    b_htim.Init.CounterMode       = TIM_COUNTERMODE_UP;
    b_htim.Init.Period            = SCHED_TICK_US - 1u;
    b_htim.Init.ClockDivision     = TIM_CLOCKDIVISION_DIV1;
    b_htim.Init.AutoReloadPreload = TIM_AUTORELOAD_PRELOAD_DISABLE;

    if (HAL_TIM_Base_Init(&b_htim) != HAL_OK) {
        Error_Handler();
    }

    b_pos  = 0u;
    b_hook = hook;
    HAL_NVIC_SetPriority(board_sched_tim_irqn(), SCHED_IRQ_PRIORITY, 0u);
    HAL_NVIC_EnableIRQ(board_sched_tim_irqn());

    if (HAL_TIM_Base_Start_IT(&b_htim) != HAL_OK) {
        Error_Handler();
    }
}

void HAL_TIM_PeriodElapsedCallback(TIM_HandleTypeDef *htim)
{
    if (htim == &b_htim) {
        i2c_sched_isr();
    }
}

void BOARD_SCHED_TIM_IRQHandler(void)
{
    HAL_TIM_IRQHandler(&b_htim);
}
