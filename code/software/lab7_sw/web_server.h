#ifndef __WEB_SERVER_H__
#define __WEB_SERVER_H__

#include "alt_types.h"
#include "includes.h"

#define TASK_STACKSIZE       4096

#define WS_INITIAL_TASK_PRIO 5
#define RX_PRIO              4
#define TX_PRIO              6

extern OS_STK WSInitialTaskStk[TASK_STACKSIZE];


#define USE_STATIC_IP 1

#define IPADDR0  192
#define IPADDR1  168
#define IPADDR2  50
#define IPADDR3  50

#define GWADDR0  192
#define GWADDR1  168
#define GWADDR2  50
#define GWADDR3  1

#define MSKADDR0 255
#define MSKADDR1 255
#define MSKADDR2 255
#define MSKADDR3 0

#define DIE_WITH_ERROR_BUFFER 256

/* Message types for RX -> TX communication */
#define MSG_SERVE_HTML      0
#define MSG_DECRYPT_DONE    1
#define MSG_OPTIONS         2
#define MSG_BAD_REQUEST     3

#define MAX_STRING_LEN      100

/* Imagem: 320x240 RGB565 = 153600 bytes (38400 palavras de 32 bits) */
#define IMG_BYTES           153600

/* Base do pixel_writer. Apos adicionar o componente no Qsys e regerar o BSP,
 * o system.h passa a definir PIXEL_WRITER_0_BASE; este fallback evita quebrar
 * o build enquanto isso. TODO: remover apos o Generate BSP. */
#ifndef PIXEL_WRITER_0_BASE
#define PIXEL_WRITER_0_BASE 0x1809060
#endif

typedef struct {
    int  fd;
    int  type;
    char data[MAX_STRING_LEN + 1];
    int  length;
} tx_message_t;

#endif /* __WEB_SERVER_H__ */
