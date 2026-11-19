#include "FreeRTOS.h"
#include "task.h"
#include "stm32f4xx_hal.h"

/* Обработчик такта ОС из порта FreeRTOS (port.c), в заголовках порта не объявлен */
void xPortSysTickHandler(void);

/*
 * Системный таймер SysTick (1 кГц) общий для ОС и HAL:
 *  - HAL_IncTick() ведёт миллисекундный счётчик HAL_GetTick(), на котором
 *    построены тайм-ауты HAL и паузы инициализации (HAL_Delay) - они
 *    выполняются ещё до запуска планировщика;
 *  - после запуска планировщика тот же такт отсчитывает время ОС.
 *
 * Обработчики SVC и PendSV - функции порта FreeRTOS (FreeRTOSConfig.h).
 * Обработчики прерываний периферии находятся в модулях своих драйверов.
 */
void SysTick_Handler(void)
{
    HAL_IncTick();

    if (xTaskGetSchedulerState() != taskSCHEDULER_NOT_STARTED) {
        xPortSysTickHandler();
    }
}
