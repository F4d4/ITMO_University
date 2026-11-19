#include "serial.h"
#include "app_config.h"
#include "fifo.h"
#include "uart_drv.h"

static uint8_t b_rx_mem[FIFO_STORAGE_SIZE(SERIAL_RX_BUF_SIZE)];
static uint8_t b_tx_mem[FIFO_STORAGE_SIZE(SERIAL_TX_BUF_SIZE)];

/*
 * Читатель rx - задача (serial_read), писатель - прерывание UART.
 * Писатель tx - задача (serial_write), читатель - прерывание UART.
 * Ровно по одному с каждой стороны, как того требует fifo.
 */
static fifo_t b_rx;
static fifo_t b_tx;

void serial_init(void (*on_rx)(void))
{
    fifo_init(&b_rx, b_rx_mem, (uint16_t)sizeof(b_rx_mem));
    fifo_init(&b_tx, b_tx_mem, (uint16_t)sizeof(b_tx_mem));

    uart_port_init(SERIAL_BAUD);
    uart_irq_start(&b_rx, &b_tx, on_rx);
}

bool serial_read(uint8_t *byte)
{
    return fifo_get(&b_rx, byte);
}

bool serial_write(const void *data, uint16_t len)
{
    if (!fifo_write(&b_tx, (const uint8_t *)data, len)) {
        return false;
    }
    uart_irq_kick();
    return true;
}
