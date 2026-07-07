/*
 * Projeto Final - NIOS II Web Server: descriptografador de imagens
 *
 * 	Threads:
 *  RXTask - recebe os pacotes da rede
 *  TXTask - transmite a resposta
 *
 * Rota POST /decrypt: recebe 153600 bytes (320x240 RGB565 LE) cifrados por XOR
 * mais o header X-Key (chave de 32 bits em hex). Em streaming, monta palavras
 * de 32 bits (little-endian), descriptografa no user_HW (XOR em hardware) e
 * escreve os 2 pixels resultantes no framebuffer via pixel_writer. A imagem
 * aparece progressivamente no monitor VGA. DHCP obtem o IP.
 */

#include "includes.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include "system.h"
#include "io.h"

#include "dm9000a.h"
#include "alt_error_handler.h"
#include "web_server.h"

/* NicheStack */
#include "ipport.h"
#include "libport.h"
#include "osport.h"
#include "tcpport.h"
#include "net.h"

#ifndef ALT_INICHE
  #error This application requires the Interniche IP Stack Software Component.
#endif

#ifndef __ucosii__
  #error This application requires MicroC/OS-II.
#endif

/* ------------------------------------------------------------------ */
/*  NicheStack network structure                                      */
/* ------------------------------------------------------------------ */
extern struct net netstatic[STATIC_NETS];

/* ------------------------------------------------------------------ */
/*  NicheStack task declarations (socket-using tasks)                  */
/* ------------------------------------------------------------------ */
TK_OBJECT(to_rxtask);
TK_ENTRY(RXTask);

TK_OBJECT(to_txtask);
TK_ENTRY(TXTask);

struct inet_taskinfo rxtaskinfo = {
    &to_rxtask,
    "rx task",
    RXTask,
    RX_PRIO,
    APP_STACK_SIZE,
};

struct inet_taskinfo txtaskinfo = {
    &to_txtask,
    "tx task",
    TXTask,
    TX_PRIO,
    APP_STACK_SIZE,
};

/* ------------------------------------------------------------------ */
/*  Shared message + synchronization                                   */
/* ------------------------------------------------------------------ */
static tx_message_t shared_msg;
OS_EVENT *tx_mbox;
OS_EVENT *ack_sem;

OS_STK WSInitialTaskStk[TASK_STACKSIZE];

/* ------------------------------------------------------------------ */
/*  Embedded HTML page (served by NIOS when browser GETs /)            */
/* ------------------------------------------------------------------ */
static const char html_page[] =
    "<!DOCTYPE html><html><head><meta charset=\"utf-8\">"
    "<title>FPGA Image Decryptor</title>"
    "<style>body{font-family:sans-serif;max-width:600px;margin:40px auto}</style>"
    "</head><body>"
    "<h2>Descriptografador de Imagens em FPGA</h2>"
    "<p>Esta placa descriptografa imagens (XOR em hardware) e as exibe no monitor "
    "VGA. Use o cliente <code>index.html</code> para enviar uma imagem cifrada via "
    "<code>POST /decrypt</code> com o header <code>X-Key</code>.</p>"
    "</body></html>";

/* ------------------------------------------------------------------ */
/*  user_HW (XOR) e pixel_writer - acesso por registrador               */
/*                                                                     */
/*  user_HW (base USER_HW_0_BASE), offsets em bytes:                    */
/*    0x00 W DATA_IN  - palavra cifrada (escrita dispara o XOR)         */
/*    0x04 W KEY      - chave de 32 bits                                */
/*    0x08 R DATA_OUT - DATA_IN xor KEY (descriptografado)             */
/*    0x0C R STATUS   - bit0 = READY                                   */
/*                                                                     */
/*  pixel_writer (base PIXEL_WRITER_0_BASE), offsets em bytes:          */
/*    0x00 W FB_ADDR  - endereco inicial no framebuffer (zera o incr.)  */
/*    0x04 W FB_DATA  - pixel RGB565 (16 LSB); auto-incrementa FB_ADDR  */
/* ------------------------------------------------------------------ */

static void userhw_set_key(unsigned int key)
{
    IOWR_32DIRECT(USER_HW_0_BASE, 0x04, key);
}

/* Escreve a palavra cifrada e le o resultado. O XOR resolve em 1 ciclo; como
 * o IORD seguinte leva varios ciclos, DATA_OUT ja esta pronto (nao e preciso
 * ler o STATUS/READY). */
static unsigned int userhw_xor(unsigned int cipher_word)
{
    IOWR_32DIRECT(USER_HW_0_BASE, 0x00, cipher_word);
    return IORD_32DIRECT(USER_HW_0_BASE, 0x08);
}

static void pw_set_addr(unsigned int addr)
{
    IOWR_32DIRECT(PIXEL_WRITER_0_BASE, 0x00, addr);
}

/* waitrequest do pixel_writer faz o backpressure no proprio barramento */
static void pw_put_pixel(unsigned int pixel16)
{
    IOWR_32DIRECT(PIXEL_WRITER_0_BASE, 0x04, pixel16 & 0xFFFF);
}

/* Buffer da imagem descriptografada, usado pela rota /decrypt_echo (devolve a
 * imagem ao cliente). 150 KB -> fica no .bss (SDRAM), nunca na pilha. */
static unsigned char img_buf[IMG_BYTES];

/* Processa um pedaco do corpo: acumula bytes em palavras de 32 bits
 * (little-endian) e descriptografa no user_HW. O resultado vai para o
 * framebuffer (se to_fb) e/ou para o buffer out (se != NULL), em RGB565 LE.
 * carry[]/cn guardam 0..3 bytes residuais entre chamadas (as palavras cruzam
 * a fronteira dos recv). total conta os bytes ja consumidos. */
static void decrypt_chunk(const unsigned char *p, int n,
                          unsigned char *carry, int *cn, long *total,
                          int to_fb, unsigned char *out)
{
    int i;
    for (i = 0; i < n && *total < IMG_BYTES; i++) {
        carry[(*cn)++] = p[i];
        if (*cn == 4) {
            unsigned int word  = (unsigned int)carry[0]
                               | ((unsigned int)carry[1] << 8)
                               | ((unsigned int)carry[2] << 16)
                               | ((unsigned int)carry[3] << 24);
            unsigned int plain = userhw_xor(word);
            if (to_fb) {
                pw_put_pixel(plain & 0xFFFF);    /* pixel baixo primeiro (LE) */
                pw_put_pixel((plain >> 16) & 0xFFFF);
            }
            if (out) {
                out[*total + 0] = (unsigned char)(plain);
                out[*total + 1] = (unsigned char)(plain >> 8);
                out[*total + 2] = (unsigned char)(plain >> 16);
                out[*total + 3] = (unsigned char)(plain >> 24);
            }
            *cn = 0;
            *total += 4;
        }
    }
}

/* Recebe e descriptografa IMG_BYTES no socket. body/body_in_buf = primeiro
 * pedaco do corpo ja lido junto dos headers. Destino: framebuffer (to_fb)
 * e/ou buffer out. Retorna o total de bytes processados. */
static long stream_decrypt(int conn_fd, char *rx_buf, int rx_buf_size,
                           const unsigned char *body, int body_in_buf,
                           int to_fb, unsigned char *out)
{
    unsigned char carry[4];
    int  carry_n = 0;
    long total   = 0;
    int  rl;

    if (body_in_buf > 0)
        decrypt_chunk(body, body_in_buf, carry, &carry_n, &total, to_fb, out);

    while (total < IMG_BYTES) {
        rl = recv(conn_fd, rx_buf, rx_buf_size, 0);
        if (rl <= 0) break;
        decrypt_chunk((unsigned char *)rx_buf, rl, carry, &carry_n, &total,
                      to_fb, out);
    }
    return total;
}

/* Envia len bytes, repetindo o send ate completar (TCP pode enviar parcial) */
static int send_all(int fd, const unsigned char *buf, int len)
{
    int sent = 0, r;
    while (sent < len) {
        r = send(fd, (void *)(buf + sent), len - sent, 0);
        if (r <= 0) return -1;
        sent += r;
    }
    return sent;
}

/* Le 8 digitos hex de "X-Key: ...." (strtoul pula o espaco inicial) */
static unsigned int parse_xkey(const char *rx_buf)
{
    char *p = strstr(rx_buf, "X-Key:");
    if (!p) return 0;
    return (unsigned int)strtoul(p + 6, NULL, 16);
}

/* ------------------------------------------------------------------ */
/*  TX response buffer (static to save stack space)                    */
/* ------------------------------------------------------------------ */
static char tx_response[2048];

/* ------------------------------------------------------------------ */
/*  RX Task  -  Thread de recepcao de pacotes                          */
/* ------------------------------------------------------------------ */
void RXTask(void *pdata)
{
    int listen_fd, conn_fd;
    struct sockaddr_in addr, client_addr;
    int client_len;
    char rx_buf[2048];
    int rx_len;
    INT8U err;

    /* Create listening socket on port 80 */
    listen_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (listen_fd < 0) {
        printf("[RX] socket() failed\n");
        while (1) TK_SLEEP(100);
    }

    addr.sin_family      = AF_INET;
    addr.sin_port        = htons(80);
    addr.sin_addr.s_addr = INADDR_ANY;

    if (bind(listen_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        printf("[RX] bind() failed\n");
        while (1) TK_SLEEP(100);
    }

    if (listen(listen_fd, 3) < 0) {
        printf("[RX] listen() failed\n");
        while (1) TK_SLEEP(100);
    }

    printf("[RX] Listening on port 80...\n");

    while (1) {
        client_len = sizeof(client_addr);
        conn_fd = accept(listen_fd, (struct sockaddr *)&client_addr, &client_len);
        if (conn_fd < 0)
            continue;

        memset(rx_buf, 0, sizeof(rx_buf));
        rx_len = recv(conn_fd, rx_buf, sizeof(rx_buf) - 1, 0);
        if (rx_len <= 0) {
            close(conn_fd);
            continue;
        }
        rx_buf[rx_len] = '\0';

        /* ---- OPTIONS (CORS preflight) ---- */
        if (strstr(rx_buf, "OPTIONS")) {
            shared_msg.fd   = conn_fd;
            shared_msg.type = MSG_OPTIONS;
            OSMboxPost(tx_mbox, (void *)&shared_msg);
            OSSemPend(ack_sem, 0, &err);
        }
        /* ---- POST /decrypt_echo : descriptografa e DEVOLVE a imagem ---- */
        /* (teste so de servidor/XOR; nao toca no pixel_writer/VGA)         */
        else if (strstr(rx_buf, "POST /decrypt_echo")) {
            char *cl   = strstr(rx_buf, "Content-Length:");
            char *body = strstr(rx_buf, "\r\n\r\n");
            int   content_len = cl ? atoi(cl + 15) : -1;
            unsigned int key  = parse_xkey(rx_buf);

            if (!body || content_len != IMG_BYTES) {
                printf("[RX] /decrypt_echo invalido (Content-Length=%d)\n", content_len);
                shared_msg.fd   = conn_fd;
                shared_msg.type = MSG_BAD_REQUEST;
                OSMboxPost(tx_mbox, (void *)&shared_msg);
                OSSemPend(ack_sem, 0, &err);
            } else {
                long total;
                int  body_in_buf;

                body += 4;
                userhw_set_key(key);

                body_in_buf = rx_len - (int)(body - rx_buf);
                total = stream_decrypt(conn_fd, rx_buf, sizeof(rx_buf),
                                       (unsigned char *)body, body_in_buf,
                                       0, img_buf);   /* nao-VGA, p/ img_buf */

                printf("[RX] /decrypt_echo key=0x%08X bytes=%ld\n", key, total);

                shared_msg.fd   = conn_fd;
                shared_msg.type = (total == IMG_BYTES) ? MSG_DECRYPT_DONE
                                                       : MSG_BAD_REQUEST;
                /* TXTask devolve img_buf quando a flag length<0 sinaliza echo */
                shared_msg.length = (total == IMG_BYTES) ? -1 : 0;
                OSMboxPost(tx_mbox, (void *)&shared_msg);
                OSSemPend(ack_sem, 0, &err);
            }
        }
        /* ---- POST /decrypt : descriptografa para o framebuffer (VGA) ---- */
        else if (strstr(rx_buf, "POST /decrypt")) {
            char *cl   = strstr(rx_buf, "Content-Length:");
            char *body = strstr(rx_buf, "\r\n\r\n");
            int   content_len = cl ? atoi(cl + 15) : -1;
            unsigned int key  = parse_xkey(rx_buf);

            if (!body || content_len != IMG_BYTES) {
                printf("[RX] /decrypt invalido (Content-Length=%d)\n", content_len);
                shared_msg.fd   = conn_fd;
                shared_msg.type = MSG_BAD_REQUEST;
                OSMboxPost(tx_mbox, (void *)&shared_msg);
                OSSemPend(ack_sem, 0, &err);
            } else {
                long total;
                int  body_in_buf;

                body += 4;
                userhw_set_key(key);
                pw_set_addr(0);

                body_in_buf = rx_len - (int)(body - rx_buf);
                total = stream_decrypt(conn_fd, rx_buf, sizeof(rx_buf),
                                       (unsigned char *)body, body_in_buf,
                                       1, NULL);       /* VGA, sem echo */

                printf("[RX] /decrypt key=0x%08X bytes=%ld\n", key, total);

                shared_msg.fd     = conn_fd;
                shared_msg.type   = (total == IMG_BYTES) ? MSG_DECRYPT_DONE
                                                         : MSG_BAD_REQUEST;
                shared_msg.length = 0;                  /* resposta "OK" curta */
                OSMboxPost(tx_mbox, (void *)&shared_msg);
                OSSemPend(ack_sem, 0, &err);
            }
        }
        /* ---- GET / (serve HTML page) ---- */
        else if (strstr(rx_buf, "GET")) {
            shared_msg.fd   = conn_fd;
            shared_msg.type = MSG_SERVE_HTML;
            OSMboxPost(tx_mbox, (void *)&shared_msg);
            OSSemPend(ack_sem, 0, &err);
        }
        /* ---- Unknown request ---- */
        else {
            close(conn_fd);
        }
    }
}

/* ------------------------------------------------------------------ */
/*  TX Task  -  Thread de transmissao de pacotes                       */
/* ------------------------------------------------------------------ */
void TXTask(void *pdata)
{
    INT8U err;
    tx_message_t *msg;
    int resp_len;

    while (1) {
        msg = (tx_message_t *)OSMboxPend(tx_mbox, 0, &err);
        if (err != OS_ERR_NONE || msg == NULL) {
            OSSemPost(ack_sem);
            continue;
        }

        switch (msg->type) {

        case MSG_SERVE_HTML:
            resp_len = sprintf(tx_response,
                "HTTP/1.1 200 OK\r\n"
                "Content-Type: text/html; charset=utf-8\r\n"
                "Content-Length: %d\r\n"
                "Access-Control-Allow-Origin: *\r\n"
                "Connection: close\r\n"
                "\r\n%s",
                (int)strlen(html_page), html_page);
            send(msg->fd, tx_response, resp_len, 0);
            printf("[TX] Served HTML page\n");
            break;

        case MSG_DECRYPT_DONE:
            if (msg->length < 0) {
                /* /decrypt_echo: devolve a imagem descriptografada (img_buf) */
                resp_len = sprintf(tx_response,
                    "HTTP/1.1 200 OK\r\n"
                    "Content-Type: application/octet-stream\r\n"
                    "Content-Length: %d\r\n"
                    "Access-Control-Allow-Origin: *\r\n"
                    "Connection: close\r\n"
                    "\r\n",
                    IMG_BYTES);
                send(msg->fd, tx_response, resp_len, 0);
                send_all(msg->fd, img_buf, IMG_BYTES);
                printf("[TX] Decrypt echo -> 200 OK (%d bytes)\n", IMG_BYTES);
            } else {
                /* /decrypt (VGA): so confirma */
                resp_len = sprintf(tx_response,
                    "HTTP/1.1 200 OK\r\n"
                    "Content-Type: text/plain; charset=utf-8\r\n"
                    "Content-Length: 2\r\n"
                    "Access-Control-Allow-Origin: *\r\n"
                    "Connection: close\r\n"
                    "\r\nOK");
                send(msg->fd, tx_response, resp_len, 0);
                printf("[TX] Decrypt done -> 200 OK\n");
            }
            break;

        case MSG_BAD_REQUEST:
            resp_len = sprintf(tx_response,
                "HTTP/1.1 400 Bad Request\r\n"
                "Content-Type: text/plain; charset=utf-8\r\n"
                "Content-Length: 3\r\n"
                "Access-Control-Allow-Origin: *\r\n"
                "Connection: close\r\n"
                "\r\nERR");
            send(msg->fd, tx_response, resp_len, 0);
            printf("[TX] Bad request -> 400\n");
            break;

        case MSG_OPTIONS:
            resp_len = sprintf(tx_response,
                "HTTP/1.1 200 OK\r\n"
                "Access-Control-Allow-Origin: *\r\n"
                "Access-Control-Allow-Methods: POST, GET, OPTIONS\r\n"
                "Access-Control-Allow-Headers: Content-Type, X-Key\r\n"
                "Content-Length: 0\r\n"
                "Connection: close\r\n"
                "\r\n");
            send(msg->fd, tx_response, resp_len, 0);
            break;
        }

        close(msg->fd);
        OSSemPost(ack_sem);
    }
}

/* ------------------------------------------------------------------ */
/*  Initial task: inits NicheStack, starts RX + TX tasks               */
/* ------------------------------------------------------------------ */
void WSInitialTask(void *pdata)
{
    INT8U error_code;
    ip_addr *ipaddr;

    alt_iniche_init();
    netmain();

    while (!iniche_net_ready)
        TK_SLEEP(1);

    /* Display obtained IP */
    ipaddr = &nets[0]->n_ipaddr;
    printf("\n========================================\n");
    printf("  IP via DHCP: %d.%d.%d.%d\n",
        ip4_addr1(*ipaddr),
        ip4_addr2(*ipaddr),
        ip4_addr3(*ipaddr),
        ip4_addr4(*ipaddr));
    printf("  Open http://%d.%d.%d.%d/ in browser\n",
        ip4_addr1(*ipaddr),
        ip4_addr2(*ipaddr),
        ip4_addr3(*ipaddr),
        ip4_addr4(*ipaddr));
    printf("========================================\n\n");

    /* Create synchronization */
    tx_mbox = OSMboxCreate(NULL);
    ack_sem = OSSemCreate(0);

    /* Start RX and TX tasks */
    TK_NEWTASK(&rxtaskinfo);
    TK_NEWTASK(&txtaskinfo);

    printf("Web Server started with RX + TX threads.\n");

    /* Delete this init task */
    error_code = OSTaskDel(OS_PRIO_SELF);
    alt_uCOSIIErrorHandler(error_code, 0);

    while (1);
}

/* ------------------------------------------------------------------ */
/*  main()                                                             */
/* ------------------------------------------------------------------ */
int main(int argc, char *argv[], char *envp[])
{
    INT8U error_code;

    /* Initialize the DM9000A ethernet controller */
    DM9000A_INSTANCE(DM9000A_0, dm9000a_0);
    DM9000A_INIT(DM9000A_0, dm9000a_0);

    OSTimeSet(0);

    error_code = OSTaskCreateExt(WSInitialTask,
                                 NULL,
                                 (void *)&WSInitialTaskStk[TASK_STACKSIZE - 1],
                                 WS_INITIAL_TASK_PRIO,
                                 WS_INITIAL_TASK_PRIO,
                                 WSInitialTaskStk,
                                 TASK_STACKSIZE,
                                 NULL,
                                 0);
    alt_uCOSIIErrorHandler(error_code, 0);

    OSStart();

    while (1);
    return -1;
}
