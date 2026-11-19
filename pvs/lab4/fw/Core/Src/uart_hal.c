#include "uart_drv.h"
#include "app_config.h"
#include "board.h"
#include "board_pins.h"
#include "main.h"
#include "stm32f4xx_hal.h"

/*
 * Драйвер UART по прерываниям на основе стандартного драйвера HAL.
 *
 * Приём. HAL_UART_Receive_IT() всё время держит заказ на один байт. Принятый
 * байт обработчик прерывания передаёт в HAL_UART_RxCpltCallback(), тот кладёт
 * его в очередь rx, сразу делает новый заказ и сообщает о байте вызывающему
 * (on_rx). Задача забирает байты из очереди, когда ей удобно.
 *
 * Передача. Задача только дописывает данные в очередь tx и вызывает
 * uart_irq_kick(), которая лишь ставит прерывание USART в ожидание. Сам
 * обработчик прерывания, если передача не идёт, отдаёт HAL_UART_Transmit_IT()
 * самый длинный непрерывный участок очереди - прямо из её памяти, без
 * копирования. Байты освобождаются в HAL_UART_TxCpltCallback(), когда они
 * действительно ушли в линию; там же запускается передача следующего
 * участка. Передача останавливается сама, когда очередь опустела.
 *
 * Взаимное исключение. После запуска обмена функции HAL для этого блока
 * вызываются только из его обработчика прерывания, поэтому задача и
 * прерывание никогда не работают с контекстом HAL одновременно. Запрещать
 * прерывание USART из задачи нельзя: задачу в этот момент может вытеснить
 * более важная, и приём простоял бы всё это время с потерей байтов.
 */

static UART_HandleTypeDef b_huart;

static fifo_t  *b_rx;
static fifo_t  *b_tx;
static void   (*b_on_rx)(void);
static uint8_t  b_rx_byte;
static uint16_t b_tx_len;   /* длина участка, отданного HAL; 0 - передача не идёт */

/* Вызывается из HAL_UART_Init(): низкоуровневая часть - тактирование и выводы */
void HAL_UART_MspInit(UART_HandleTypeDef *huart)
{
    if (huart != &b_huart) {
        return;
    }

    board_uart_hw_init();

    /* Приоритет назначается заранее, а само прерывание разрешается при запуске обмена */
    HAL_NVIC_SetPriority(board_uart_irqn(), SERIAL_IRQ_PRIORITY, 0u);
    HAL_NVIC_DisableIRQ(board_uart_irqn());
}

void uart_port_init(uint32_t baud)
{
    b_huart.Instance          = board_uart_regs();
    b_huart.Init.BaudRate     = baud;
    b_huart.Init.WordLength   = UART_WORDLENGTH_8B;
    b_huart.Init.StopBits     = UART_STOPBITS_1;
    b_huart.Init.Parity       = UART_PARITY_NONE;
    b_huart.Init.Mode         = UART_MODE_TX_RX;
    b_huart.Init.HwFlowCtl    = UART_HWCONTROL_NONE;
    b_huart.Init.OverSampling = UART_OVERSAMPLING_16;

    if (HAL_UART_Init(&b_huart) != HAL_OK) {
        Error_Handler();
    }
}

static void uart_irq_rx_arm(void)
{
    if (HAL_UART_Receive_IT(&b_huart, &b_rx_byte, 1u) != HAL_OK) {
        Error_Handler();
    }
}

/* Только в прерывании USART (или до его разрешения) */
static void uart_irq_tx_next(void)
{
    const uint8_t *data;
    const uint16_t len = fifo_peek_linear(b_tx, &data);

    b_tx_len = len;
    if (len == 0u) {
        return;
    }
    if (HAL_UART_Transmit_IT(&b_huart, data, len) != HAL_OK) {
        Error_Handler();
    }
}

void HAL_UART_RxCpltCallback(UART_HandleTypeDef *huart)
{
    if (huart != &b_huart) {
        return;
    }
    /* Очередь полна - байт теряется: принятые раньше данные важнее */
    (void)fifo_put(b_rx, b_rx_byte);
    uart_irq_rx_arm();
    b_on_rx();
}

void HAL_UART_TxCpltCallback(UART_HandleTypeDef *huart)
{
    if (huart != &b_huart) {
        return;
    }
    fifo_drop(b_tx, b_tx_len);
    uart_irq_tx_next();
}

void HAL_UART_ErrorCallback(UART_HandleTypeDef *huart)
{
    if (huart != &b_huart) {
        return;
    }
    /*
     * Переполнение приёмника (ORE) HAL считает блокирующей ошибкой: приём
     * прекращается, RxState возвращается в READY. Ошибки кадра и шума
     * приём не прерывают. Возобновляем приём, только если он остановлен.
     */
    if (huart->RxState == HAL_UART_STATE_READY) {
        uart_irq_rx_arm();
    }
}

void uart_irq_start(fifo_t *rx, fifo_t *tx, void (*on_rx)(void))
{
    b_rx     = rx;
    b_tx     = tx;
    b_on_rx  = on_rx;
    b_tx_len = 0u;

    /* Прерывание ещё запрещено в NVIC: заказ на приём делается без гонок */
    HAL_NVIC_ClearPendingIRQ(board_uart_irqn());
    uart_irq_rx_arm();
    HAL_NVIC_EnableIRQ(board_uart_irqn());
}

void uart_irq_kick(void)
{
    HAL_NVIC_SetPendingIRQ(board_uart_irqn());
}

/*
 * Вектор блока USART стенда. Библиотечный обработчик по флагам определяет
 * причину прерывания и вызывает HAL_UART_RxCpltCallback / TxCpltCallback /
 * ErrorCallback. После него, если передача не идёт, а в очереди есть данные
 * (прерывание поставила в ожидание uart_irq_kick), передача запускается.
 */
void BOARD_UART_IRQHandler(void)
{
    HAL_UART_IRQHandler(&b_huart);

    if (b_tx_len == 0u) {
        uart_irq_tx_next();
    }
}
