// ============================================================================
// sim_main.cpp - Simulador RTL en tiempo real (Verilator) + Puente UART PTY
//
// Soporta 3 modos de arranque:
//   --mode menu   (default interactivo): arranca en la pantalla original de
//                 titulo "P O N G / FPGBC" permitiendo navegar libremente
//                 CONTRA IA (FACIL/NORMAL/DIFICIL) y 1 VS 1 (LOCAL/CABLE).
//                 Al entrar a 1 VS 1 -> CABLE en FPGBC #1, la FPGBC #2 entra
//                 automaticamente a CABLE para completar el enlace UART real.
//   --mode dual   (demo continua Dual-FPGA): navega ambas consolas a 1 VS 1
//                 CABLE y mantiene partidas continuas indefinidamente.
//   --mode single (demo continua 1P IA): navega a CONTRA IA -> NORMAL.
// ============================================================================
#include <verilated.h>
#include "Vpong_sim_dual_top.h"

#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <errno.h>
#include <fcntl.h>
#include <iostream>
#include <string>
#include <termios.h>
#include <thread>
#include <unistd.h>

static volatile sig_atomic_t g_stop = 0;

static void handle_signal(int) {
    g_stop = 1;
}

// Mascaras de botones FPGBC (firmware/common/hal.h)
static constexpr uint8_t BTN_UP     = 0x01;
static constexpr uint8_t BTN_DOWN   = 0x02;
static constexpr uint8_t BTN_LEFT   = 0x04;
static constexpr uint8_t BTN_RIGHT  = 0x08;
static constexpr uint8_t BTN_A      = 0x10;
static constexpr uint8_t BTN_B      = 0x20;
static constexpr uint8_t BTN_START  = 0x40;
static constexpr uint8_t BTN_SELECT = 0x80;

// Estados decodificados por sim_ppu_snoop
static constexpr uint8_t ST_TITLE     = 0;
static constexpr uint8_t ST_SERVE     = 1;
static constexpr uint8_t ST_PLAY      = 2;
static constexpr uint8_t ST_PAUSE     = 3;
static constexpr uint8_t ST_OVER      = 4;
static constexpr uint8_t ST_LINK_WAIT = 5;
static constexpr uint8_t ST_LOST      = 6;

// Roles
static constexpr uint8_t ROL_MAESTRO = 2;
static constexpr uint8_t ROL_ESCLAVO = 3;

// Receptor UART 8N1 independiente @ 40 MHz / 57600 baudios (CLKS_PER_BIT=694)
struct SoftUartRx {
    static constexpr int CLKS_PER_BIT = 694;
    static constexpr int HALF_BIT     = 347;

    enum State { IDLE, START, DATA, STOP };
    State    state    = IDLE;
    int      cnt      = 0;
    int      bit_idx  = 0;
    uint8_t  shift    = 0;
    uint64_t rx_bytes = 0;
    uint64_t rx_errs  = 0;

    bool tick(uint8_t rx_line, uint8_t &out_byte) {
        switch (state) {
            case IDLE:
                if (rx_line == 0) { state = START; cnt = 0; }
                return false;
            case START:
                if (cnt == HALF_BIT) {
                    if (rx_line == 0) { state = DATA; cnt = 0; bit_idx = 0; shift = 0; }
                    else              { state = IDLE; }
                } else { cnt++; }
                return false;
            case DATA:
                if (cnt == CLKS_PER_BIT - 1) {
                    cnt = 0;
                    shift |= static_cast<uint8_t>((rx_line & 1U) << bit_idx);
                    if (bit_idx == 7) state = STOP;
                    else              bit_idx++;
                } else { cnt++; }
                return false;
            case STOP:
                if (cnt == CLKS_PER_BIT - 1) {
                    state = IDLE;
                    if (rx_line == 1) { out_byte = shift; rx_bytes++; return true; }
                    else              { rx_errs++; return false; }
                } else { cnt++; }
                return false;
        }
        return false;
    }
};

static bool configure_serial_57600_8n1(int fd) {
    struct termios tio;
    if (tcgetattr(fd, &tio) != 0) return false;
    cfmakeraw(&tio);
    cfsetispeed(&tio, B57600);
    cfsetospeed(&tio, B57600);
    tio.c_cflag = (tio.c_cflag & ~CSIZE) | CS8;
    tio.c_cflag &= ~(PARENB | PARODD | CSTOPB | CRTSCTS);
    tio.c_cflag |= (CLOCAL | CREAD);
    tio.c_cc[VMIN]  = 0;
    tio.c_cc[VTIME] = 0;
    return tcsetattr(fd, TCSANOW, &tio) == 0;
}

static int open_pty_master(std::string &slave_path) {
    int master_fd = posix_openpt(O_RDWR | O_NOCTTY);
    if (master_fd < 0) return -1;
    if (grantpt(master_fd) != 0 || unlockpt(master_fd) != 0) {
        close(master_fd);
        return -1;
    }
    char *name = ptsname(master_fd);
    if (!name) { close(master_fd); return -1; }
    slave_path = name;
    configure_serial_57600_8n1(master_fd);
    int flags = fcntl(master_fd, F_GETFL, 0);
    fcntl(master_fd, F_SETFL, flags | O_NONBLOCK);
    return master_fd;
}

static int open_existing_device(const std::string &path) {
    int fd = open(path.c_str(), O_RDWR | O_NOCTTY | O_NONBLOCK);
    if (fd < 0) return -1;
    configure_serial_57600_8n1(fd);
    return fd;
}

static void write_all_nonblock(int fd, uint8_t b) {
    if (fd < 0) return;
    ssize_t rc = write(fd, &b, 1);
    (void)rc;
}

struct ControlParser {
    uint8_t buf[4] = {0};
    int     idx    = 0;

    bool feed(uint8_t b, uint8_t &cmd, uint8_t &arg) {
        if (idx == 0) {
            if (b == 0xC3) { buf[0] = b; idx = 1; }
            return false;
        }
        buf[idx++] = b;
        if (idx == 4) {
            idx = 0;
            uint8_t expected = static_cast<uint8_t>(buf[1] ^ buf[2] ^ 0x5AU);
            if (buf[3] == expected) {
                cmd = buf[1];
                arg = buf[2];
                return true;
            }
        }
        return false;
    }
};

// Controlador de manos virtuales sobre btn1_n / btn2_n
struct AutoPilot {
    bool dual_mode      = true;
    bool enabled        = false; // true = demo automatica; false = navegacion manual por menus
    bool peer_assist    = true;  // en modo menu: al elegir CABLE en J1, J2 se une automaticamente
    int  menu_timer     = 0;
    int  peer_timer     = 0;
    int  serve_wait     = 0;
    int  over_wait      = 0;
    uint32_t rally_tick = 0;
    bool prev_cable_ok  = true;

    void reset() {
        menu_timer = 0;
        peer_timer = 0;
        serve_wait = 0;
        over_wait  = 0;
        rally_tick = 0;
    }

    static uint8_t cable_menu_step(int timer) {
        int phase = (timer - 1) % 6;
        int step  = (timer - 1) / 6;
        if (phase >= 2) return 0;
        switch (step) {
            case 1: return BTN_DOWN;  // 1 VS 1
            case 2: return BTN_START; // entrar a 1 VS 1
            case 3: return BTN_DOWN;  // CABLE
            case 4: return BTN_START; // CONECTANDO
            default: return 0;
        }
    }

    void compute(uint8_t st1, uint8_t st2, uint8_t role1, uint8_t role2,
                 uint8_t p1y, uint8_t p2y, uint8_t bx_b32, uint8_t by_b32,
                 bool cable_ok, uint8_t manual_b2, uint8_t &b1, uint8_t &b2) {
        b1 = 0;
        b2 = 0;

        if (cable_ok && !prev_cable_ok) {
            menu_timer = 0;
            peer_timer = 0;
        }
        prev_cable_ok = cable_ok;

        // Modo manual interactivo: el usuario navega todos los menus libremente.
        // Si entra a 1 VS 1 -> CABLE en FPGBC #1, FPGBC #2 se une por cable real.
        if (!enabled) {
            if (peer_assist && cable_ok) {
                if (st1 == ST_LINK_WAIT && st2 == ST_TITLE) {
                    peer_timer++;
                    b2 = cable_menu_step(peer_timer);
                    if (peer_timer > 36) peer_timer = 0;
                    return;
                }
                if (st1 == ST_LINK_WAIT && st2 == ST_LOST) {
                    peer_timer++;
                    if ((peer_timer & 3) == 0) b2 = BTN_SELECT;
                    return;
                }
                peer_timer = 0;

                // En partida 1 VS 1 por cable, si no hay teclas manuales para J2,
                // la segunda consola mueve su paleta para poder jugar una persona sola
                bool cable_match = (role1 == ROL_MAESTRO && role2 == ROL_ESCLAVO) ||
                                   (role1 == ROL_ESCLAVO && role2 == ROL_MAESTRO);
                if (cable_match && manual_b2 == 0) {
                    bool n2_is_p1 = (role2 == ROL_MAESTRO);
                    uint8_t m_st  = n2_is_p1 ? st2 : st1;
                    if (m_st == ST_PLAY) {
                        rally_tick++;
                        int ball_y = static_cast<int>(by_b32) - 32;
                        int err    = ((rally_tick / 120U) % 3U == 1U) ? 20 : 0;
                        int cy     = static_cast<int>(n2_is_p1 ? p1y : p2y) + 16;
                        int ty     = ball_y + 4 + err;
                        if (ty < cy - 3)      b2 = BTN_UP;
                        else if (ty > cy + 3) b2 = BTN_DOWN;
                    }
                }
            }
            return;
        }

        // Modo demo continua (dual o single)
        if (dual_mode) {
            if (cable_ok && (st1 == ST_LOST || st2 == ST_LOST)) {
                if ((rally_tick & 3U) == 0U) {
                    if (st1 == ST_LOST) b1 |= BTN_SELECT;
                    if (st2 == ST_LOST) b2 |= BTN_SELECT;
                }
                rally_tick++;
                menu_timer = 0;
                return;
            }

            if (st1 == ST_TITLE || st2 == ST_TITLE) {
                serve_wait = 0;
                over_wait  = 0;
                menu_timer++;
                uint8_t mask = cable_menu_step(menu_timer);
                if (menu_timer > 36) menu_timer = 0;
                if (st1 == ST_TITLE) b1 = mask;
                if (st2 == ST_TITLE) b2 = mask;
                return;
            }

            if (st1 == ST_LINK_WAIT || st2 == ST_LINK_WAIT) {
                menu_timer = 0;
                return;
            }

            bool n1_master = (role1 == ROL_MAESTRO) || (role2 == ROL_ESCLAVO);
            uint8_t m_st   = n1_master ? st1 : st2;

            if (m_st == ST_SERVE) {
                over_wait = 0;
                serve_wait++;
                if (serve_wait >= 14 && serve_wait <= 16) {
                    if (n1_master) b1 |= BTN_START;
                    else           b2 |= BTN_START;
                }
                if (serve_wait > 24) serve_wait = 0;
                return;
            }

            if (m_st == ST_OVER) {
                serve_wait = 0;
                over_wait++;
                if (over_wait >= 35 && over_wait <= 37) {
                    if (n1_master) b1 |= BTN_START;
                    else           b2 |= BTN_START;
                }
                if (over_wait > 45) over_wait = 0;
                return;
            }

            if (m_st == ST_PLAY) {
                serve_wait = 0;
                over_wait  = 0;
                rally_tick++;
                int ball_x = static_cast<int>(bx_b32) - 32;
                int ball_y = static_cast<int>(by_b32) - 32;
                int target_y = ball_y + 4;

                int err1 = ((rally_tick / 110U) % 3U == 1U) ? 24 : 0;
                int err2 = ((rally_tick / 130U) % 3U == 2U) ? -24 : 0;
                int c1   = static_cast<int>(p1y) + 16;
                int c2   = static_cast<int>(p2y) + 16;

                uint8_t mb = 0, sb = 0;
                int t1 = (ball_x < 105) ? (target_y + err1) : 78;
                int t2 = (ball_x > 55)  ? (target_y + err2) : 78;

                if (t1 < c1 - 3)      mb = BTN_UP;
                else if (t1 > c1 + 3) mb = BTN_DOWN;
                if (t2 < c2 - 3)      sb = BTN_UP;
                else if (t2 > c2 + 3) sb = BTN_DOWN;

                if (n1_master) { b1 = mb; b2 = sb; }
                else           { b1 = sb; b2 = mb; }
            }
        } else {
            if (st1 == ST_TITLE) {
                serve_wait = 0;
                over_wait  = 0;
                menu_timer++;
                int phase = (menu_timer - 1) % 6;
                int step  = (menu_timer - 1) / 6;
                if (phase < 2 && (step == 1 || step == 2)) b1 = BTN_START;
                if (step > 4) menu_timer = 0;
                return;
            }
            if (st1 == ST_SERVE) {
                over_wait = 0;
                serve_wait++;
                if (serve_wait >= 12 && serve_wait <= 14) b1 |= BTN_START;
                if (serve_wait > 22) serve_wait = 0;
                return;
            }
            if (st1 == ST_OVER) {
                serve_wait = 0;
                over_wait++;
                if (over_wait >= 35 && over_wait <= 37) b1 |= BTN_START;
                if (over_wait > 45) over_wait = 0;
                return;
            }
            if (st1 == ST_PLAY) {
                serve_wait = 0;
                over_wait  = 0;
                rally_tick++;
                int ball_y = static_cast<int>(by_b32) - 32;
                int err1   = ((rally_tick / 150U) % 5U == 2U) ? 20 : 0;
                int c1     = static_cast<int>(p1y) + 16;
                int t1     = ball_y + 4 + err1;
                if (t1 < c1 - 3)      b1 = BTN_UP;
                else if (t1 > c1 + 3) b1 = BTN_DOWN;
            }
        }
    }
};

int main(int argc, char **argv) {
    std::string mode      = "menu";
    std::string device    = "";
    std::string port_file = "";
    int         src_init  = 0;
    int         target_fps = 30;
    uint64_t    max_frames = 0;
    bool        auto_flag_set = false;
    bool        auto_play = false;

    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--mode" && i + 1 < argc) mode = argv[++i];
        else if (a == "--device" && i + 1 < argc) device = argv[++i];
        else if (a == "--port-file" && i + 1 < argc) port_file = argv[++i];
        else if (a == "--source" && i + 1 < argc) src_init = std::atoi(argv[++i]) ? 1 : 0;
        else if (a == "--fps" && i + 1 < argc) target_fps = std::atoi(argv[++i]);
        else if (a == "--max-frames" && i + 1 < argc) max_frames = std::strtoull(argv[++i], nullptr, 10);
        else if (a == "--no-auto") { auto_play = false; auto_flag_set = true; }
        else if (a == "--auto")    { auto_play = true;  auto_flag_set = true; }
    }

    if (!auto_flag_set) {
        auto_play = (mode == "dual" || mode == "single");
    }

    std::signal(SIGINT, handle_signal);
    std::signal(SIGTERM, handle_signal);
    std::signal(SIGPIPE, SIG_IGN);

    int         pty_fd = -1;
    std::string slave_path;
    if (device.empty()) {
        pty_fd = open_pty_master(slave_path);
        if (pty_fd < 0) {
            std::perror("ERROR: No se pudo crear pseudo-terminal Linux PTY");
            return 1;
        }
    } else {
        slave_path = device;
        pty_fd = open_existing_device(device);
        if (pty_fd < 0) {
            std::perror("ERROR: No se pudo abrir dispositivo serie virtual");
            return 1;
        }
    }

    if (!port_file.empty()) {
        FILE *fp = std::fopen(port_file.c_str(), "w");
        if (fp) {
            std::fprintf(fp, "%s\n", slave_path.c_str());
            std::fclose(fp);
        }
    }

    std::printf("VIRTUAL_UART_PORT=%s\n", slave_path.c_str());
    std::printf("SIM_CONFIG mode=%s baud=57600 8N1 source=FPGBC#%d target_fps=%d auto=%d\n",
                mode.c_str(), src_init + 1, target_fps, auto_play ? 1 : 0);
    std::fflush(stdout);

    Verilated::commandArgs(argc, argv);
    auto *top = new Vpong_sim_dual_top;

    bool     cable_ok       = (mode != "single");
    uint8_t  telem_src      = static_cast<uint8_t>(src_init);
    uint8_t  manual_b1      = 0;
    uint8_t  manual_b2      = 0;
    int      noise_inject   = 0;
    int      reset_cycles   = 20;
    int      sync_bg_hold   = 0;
    int      sync_tile_hold = 0;

    AutoPilot pilot;
    pilot.dual_mode = (mode != "single");
    pilot.enabled   = auto_play;

    SoftUartRx    uart_rx;
    ControlParser ctrl;

    top->clk             = 0;
    top->resetn          = 0;
    top->btn1_n          = 0xFF;
    top->btn2_n          = 0xFF;
    top->cable_ok        = cable_ok ? 1 : 0;
    top->telem_src_sel   = telem_src;
    top->auto_play_flag  = pilot.enabled ? 1 : 0;
    top->sync_bg_pulse   = 0;
    top->sync_tile_pulse = 0;
    top->eval();

    uint16_t last_f1 = 0, last_f2 = 0;
    uint64_t sim_frames   = 0;
    uint64_t total_cycles = 0;
    uint64_t link_oe_errs = 0;
    uint64_t bus_faults   = 0;
    int      tx_pkt_pos   = 0;
    uint8_t  tx_pkt_id    = 0;
    uint8_t  prev_tx_byte = 0;

    auto t_start      = std::chrono::steady_clock::now();
    auto t_last_frame = t_start;

    while (!g_stop && !Verilated::gotFinish()) {
        if ((total_cycles & 4095ULL) == 0ULL && pty_fd >= 0) {
            uint8_t rxbuf[64];
            ssize_t n = read(pty_fd, rxbuf, sizeof(rxbuf));
            for (ssize_t i = 0; i < n; ++i) {
                uint8_t cmd = 0, arg = 0;
                if (ctrl.feed(rxbuf[i], cmd, arg)) {
                    switch (cmd) {
                        case 0x01: manual_b1 = arg; break;
                        case 0x02: manual_b2 = arg; break;
                        case 0x03:
                            pilot.enabled = (arg != 0);
                            if (arg == 1) { pilot.dual_mode = true;  cable_ok = true; }
                            if (arg == 2) { pilot.dual_mode = false; }
                            break;
                        case 0x04: telem_src = (arg != 0) ? 1 : 0; break;
                        case 0x05: cable_ok  = (arg != 0); break;
                        case 0x06: noise_inject += (arg ? arg : 3); break;
                        case 0x07:
                            reset_cycles = 20;
                            pilot.reset();
                            break;
                        case 0x08:
                            sync_bg_hold = 2;
                            if (arg != 0) sync_tile_hold = 2;
                            break;
                        default: break;
                    }
                }
            }
        }

        if (reset_cycles > 0) {
            top->resetn = 0;
            reset_cycles--;
        } else {
            top->resetn = 1;
        }
        top->cable_ok        = cable_ok ? 1 : 0;
        top->telem_src_sel   = telem_src;
        top->auto_play_flag  = pilot.enabled ? 1 : 0;
        top->sync_bg_pulse   = (sync_bg_hold > 0) ? 1 : 0;
        top->sync_tile_pulse = (sync_tile_hold > 0) ? 1 : 0;
        if (sync_bg_hold > 0)   sync_bg_hold--;
        if (sync_tile_hold > 0) sync_tile_hold--;

        top->clk = 1;
        top->eval();

        if (top->resetn) {
            if (top->link_oe1 || top->link_oe2) link_oe_errs++;
            if (top->bus_fault1 || top->bus_fault2) bus_faults++;

            uint8_t tx_byte = 0;
            if (uart_rx.tick(top->telem_uart_tx, tx_byte)) {
                if (prev_tx_byte == 0xAAU && tx_byte == 0x55U) {
                    tx_pkt_pos = 1;
                    tx_pkt_id  = 0;
                } else if (tx_pkt_pos > 0 && tx_pkt_pos < 27) {
                    tx_pkt_pos++;
                    if (tx_pkt_pos == 2) tx_pkt_id = tx_byte;
                } else {
                    tx_pkt_pos = 0;
                }
                prev_tx_byte = tx_byte;

                // Corrupcion controlada en byte de payload #10 de paquetes STATE (0x10)
                if (noise_inject > 0 && tx_pkt_id == 0x10U && tx_pkt_pos == 10) {
                    tx_byte ^= 0x5AU;
                    noise_inject--;
                }
                write_all_nonblock(pty_fd, tx_byte);
            }

            uint16_t f1 = static_cast<uint16_t>(top->status1 & 0xFFFFU);
            uint16_t f2 = static_cast<uint16_t>(top->status2 & 0xFFFFU);
            bool tick_frame = (telem_src == 0) ? (f1 != last_f1) : (f2 != last_f2);
            if (f1 != last_f1 || f2 != last_f2) {
                last_f1 = f1;
                last_f2 = f2;

                uint8_t ab1 = 0, ab2 = 0;
                bool n1_master = (top->n1_role == ROL_MAESTRO) || (top->n2_role == ROL_ESCLAVO);
                uint8_t ref_p1y = n1_master ? top->n1_p1_y : top->n2_p1_y;
                uint8_t ref_p2y = n1_master ? top->n1_p2_y : top->n2_p2_y;
                uint8_t ref_bx  = n1_master ? top->n1_ball_x_b32 : top->n2_ball_x_b32;
                uint8_t ref_by  = n1_master ? top->n1_ball_y_b32 : top->n2_ball_y_b32;

                pilot.compute(top->n1_game_state, top->n2_game_state,
                              top->n1_role, top->n2_role,
                              ref_p1y, ref_p2y, ref_bx, ref_by,
                              cable_ok, manual_b2, ab1, ab2);

                uint8_t b1 = static_cast<uint8_t>(ab1 | manual_b1);
                uint8_t b2 = static_cast<uint8_t>(ab2 | manual_b2);
                top->btn1_n = static_cast<uint8_t>(~b1);
                top->btn2_n = static_cast<uint8_t>(~b2);
            }

            if (tick_frame) {
                sim_frames++;
                if (target_fps > 0) {
                    auto now = std::chrono::steady_clock::now();
                    auto target_us = std::chrono::microseconds(1000000 / target_fps);
                    auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(now - t_last_frame);
                    if (elapsed < target_us) {
                        std::this_thread::sleep_for(target_us - elapsed);
                    }
                    t_last_frame = std::chrono::steady_clock::now();
                }
                if (max_frames > 0 && sim_frames >= max_frames) {
                    break;
                }
            }
        }

        top->clk = 0;
        top->eval();
        total_cycles++;
    }

    auto t_end = std::chrono::steady_clock::now();
    double secs = std::chrono::duration<double>(t_end - t_start).count();
    double fps  = (secs > 0.0) ? (static_cast<double>(sim_frames) / secs) : 0.0;

    std::printf(
        "SIM_SUMMARY frames=%llu cycles=%llu uart_bytes=%llu uart_err=%llu pkts=%u "
        "link_oe_err=%llu bus_faults=%llu wall_s=%.2f fps=%.2f\n",
        static_cast<unsigned long long>(sim_frames),
        static_cast<unsigned long long>(total_cycles),
        static_cast<unsigned long long>(uart_rx.rx_bytes),
        static_cast<unsigned long long>(uart_rx.rx_errs),
        static_cast<unsigned>(top->telem_pkts_sent),
        static_cast<unsigned long long>(link_oe_errs),
        static_cast<unsigned long long>(bus_faults),
        secs, fps);
    std::fflush(stdout);

    if (pty_fd >= 0) close(pty_fd);
    delete top;
    return (link_oe_errs == 0 && bus_faults == 0 && uart_rx.rx_errs == 0) ? 0 : 1;
}
