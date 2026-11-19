#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

#include <stdint.h>

/*
 * Настройка ядра FreeRTOS (V11.1.0, порт GCC/ARM_CM4F) для STM32F427VIT6.
 */

extern uint32_t SystemCoreClock;
void Error_Handler(void);

/* --- Планировщик --- */
#define configUSE_PREEMPTION                     1
#define configUSE_TIME_SLICING                   1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION  1   /* выбор задачи командой CLZ */
#define configUSE_TICKLESS_IDLE                  0
#define configCPU_CLOCK_HZ                       (SystemCoreClock)
#define configTICK_RATE_HZ                       1000
#define configTICK_TYPE_WIDTH_IN_BITS            TICK_TYPE_WIDTH_32_BITS
#define configMAX_PRIORITIES                     5
#define configMINIMAL_STACK_SIZE                 128   /* слов; стек задачи бездействия */
#define configMAX_TASK_NAME_LEN                  12
#define configIDLE_SHOULD_YIELD                  1

/* --- Средства синхронизации --- */
#define configUSE_TASK_NOTIFICATIONS             1
#define configTASK_NOTIFICATION_ARRAY_ENTRIES    1
#define configUSE_MUTEXES                        1
#define configUSE_RECURSIVE_MUTEXES              0
#define configUSE_COUNTING_SEMAPHORES            0
#define configQUEUE_REGISTRY_SIZE                0
#define configUSE_TIMERS                         0
#define configUSE_CO_ROUTINES                    0
/*
 * Задачи программных таймеров нет, но V11.1.0 компилирует её память при
 * любом configUSE_TIMERS. Функция никем не вызывается и вместе с массивом
 * удаляется компоновщиком (--gc-sections); размер нужен только для сборки.
 */
#define configTIMER_TASK_STACK_DEPTH             configMINIMAL_STACK_SIZE

/*
 * Память только статическая: стеки и блоки управления задач - массивы,
 * размещённые компоновщиком, куча ОС не нужна. Память задачи бездействия
 * предоставляет само ядро.
 */
#define configSUPPORT_STATIC_ALLOCATION          1
#define configSUPPORT_DYNAMIC_ALLOCATION         0
#define configKERNEL_PROVIDED_STATIC_MEMORY      1

/*
 * Несколько задач форматируют строки функциями newlib (snprintf): у каждой
 * задачи своя структура _reent, переключаемая вместе с задачей.
 */
#define configUSE_NEWLIB_REENTRANT               1

/* --- Контроль ошибок --- */
#define configCHECK_FOR_STACK_OVERFLOW           2   /* граница и метка в конце стека */
#define configUSE_MALLOC_FAILED_HOOK             0
#define configUSE_IDLE_HOOK                      0
#define configUSE_TICK_HOOK                      0
#define configASSERT(x)                          do { if ((x) == 0) { Error_Handler(); } } while (0)

/*
 * --- Приоритеты прерываний (Cortex-M4, 4 бита приоритета, группировка NVIC 4) ---
 *
 * Ядро ОС (SysTick, PendSV) работает на самом низком приоритете 15.
 * Критические секции ОС маскируют прерывания с приоритетом 5..15; только
 * такие обработчики могут вызывать функции ...FromISR. Обработчики с
 * приоритетом 0..4 ОС никогда не задерживает, но и обращаться к ней они
 * не могут (в программе это I2C, приоритет 1).
 */
#define configPRIO_BITS                               4
#define configLIBRARY_LOWEST_INTERRUPT_PRIORITY       15
#define configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY  5
#define configKERNEL_INTERRUPT_PRIORITY      (configLIBRARY_LOWEST_INTERRUPT_PRIORITY << (8 - configPRIO_BITS))
#define configMAX_SYSCALL_INTERRUPT_PRIORITY (configLIBRARY_MAX_SYSCALL_INTERRUPT_PRIORITY << (8 - configPRIO_BITS))

/* --- Состав API --- */
#define INCLUDE_vTaskDelay                       1
#define INCLUDE_xTaskDelayUntil                  1
#define INCLUDE_xTaskGetSchedulerState           1
#define INCLUDE_vTaskSuspend                     1   /* portMAX_DELAY - ожидание без тайм-аута */
#define INCLUDE_vTaskDelete                      0
#define INCLUDE_vTaskPrioritySet                 0
#define INCLUDE_uxTaskPriorityGet                0

/*
 * Обработчики исключений порта под именами векторов из файла начальной
 * загрузки. SysTick_Handler - в stm32f4xx_it.c: системный таймер общий
 * для ОС и счётчика миллисекунд HAL.
 */
#define vPortSVCHandler     SVC_Handler
#define xPortPendSVHandler  PendSV_Handler

#endif /* FREERTOS_CONFIG_H */
