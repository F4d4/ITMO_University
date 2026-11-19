#ifndef TELEMETRY_TASK_H
#define TELEMETRY_TASK_H

/*
 * Задача телеметрии: каждые ACC_REPORT_PERIOD_MS отправляет на ПК показания
 * акселерометра, направление силы тяжести и текущий тип указателя.
 */

/* До запуска планировщика */
void telemetry_task_create(void);

#endif /* TELEMETRY_TASK_H */
