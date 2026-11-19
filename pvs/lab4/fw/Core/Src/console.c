#include <stdarg.h>
#include <stdio.h>

#include "FreeRTOS.h"
#include "semphr.h"

#include "console.h"
#include "app_config.h"
#include "serial.h"

/*
 * У очереди передачи может быть только один писатель, а печатают несколько
 * задач. Строка формируется на стеке вызывающей задачи без блокировок, а
 * её запись в очередь выполняется под мьютексом. Наследование приоритета
 * не даёт задаче низкого приоритета, захватившей мьютекс, надолго
 * задержать более важную.
 */
static StaticSemaphore_t b_lock_mem;
static SemaphoreHandle_t b_lock;

void console_init(void)
{
    b_lock = xSemaphoreCreateMutexStatic(&b_lock_mem);
}

bool console_message(const char *fmt, ...)
{
    char    line[CONSOLE_LINE_MAX];
    va_list args;

    /* Два последних байта буфера оставлены под завершающий перевод строки */
    const size_t room = sizeof(line) - 2u;

    va_start(args, fmt);
    int len = vsnprintf(line, room, fmt, args);
    va_end(args);

    /* vsnprintf сообщает полную длину; не поместившийся хвост обрезан */
    if ((size_t)len >= room) {
        len = (int)room - 1;
    }
    line[len++] = '\r';
    line[len++] = '\n';

    (void)xSemaphoreTake(b_lock, portMAX_DELAY);
    const bool queued = serial_write(line, (uint16_t)len);
    (void)xSemaphoreGive(b_lock);

    return queued;
}
