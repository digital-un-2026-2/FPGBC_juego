/*
 * gbshim_raylib.c - Ventana y teclado con raylib para la mini Game Boy.
 *
 * Teclas:  flechas o WASD = cruceta   Z = A   X = B
 *          Enter = START   Shift derecho o Backspace = SELECT   Esc = salir
 */
#include "raylib.h"
#include "gbshim.h"

/* Escala de la ventana: cada pixel de la Game Boy ocupa SCALE x SCALE.
 * Se cambia al compilar: make CFLAGS_EXTRA=-DGB_SCALE=3 */
#ifndef GB_SCALE
#define GB_SCALE 4
#endif

static Texture2D tex;

void plat_init(void)
{
    Image img;
    InitWindow(GB_W * GB_SCALE, GB_H * GB_SCALE, "FPGBC - Mario y Pong (simulador PC)");
    SetTargetFPS(60);
    img = GenImageColor(GB_W, GB_H, BLACK);
    ImageFormat(&img, PIXELFORMAT_UNCOMPRESSED_R8G8B8A8);
    tex = LoadTextureFromImage(img);
    UnloadImage(img);
    SetTextureFilter(tex, TEXTURE_FILTER_POINT);
}

void plat_present(const uint8_t *rgba)
{
    UpdateTexture(tex, rgba);
    BeginDrawing();
    ClearBackground(BLACK);
    DrawTexturePro(tex,
                   (Rectangle){ 0, 0, GB_W, GB_H },
                   (Rectangle){ 0, 0, GB_W * GB_SCALE, GB_H * GB_SCALE },
                   (Vector2){ 0, 0 }, 0.0f, WHITE);
    EndDrawing();                       /* con SetTargetFPS(60) esto marca el ritmo */
}

uint8_t plat_joypad(void)
{
    uint8_t j = 0;
    if (IsKeyDown(KEY_RIGHT) || IsKeyDown(KEY_D)) j |= 0x01;   /* J_RIGHT  */
    if (IsKeyDown(KEY_LEFT)  || IsKeyDown(KEY_A)) j |= 0x02;   /* J_LEFT   */
    if (IsKeyDown(KEY_UP)    || IsKeyDown(KEY_W)) j |= 0x04;   /* J_UP     */
    if (IsKeyDown(KEY_DOWN)  || IsKeyDown(KEY_S)) j |= 0x08;   /* J_DOWN   */
    if (IsKeyDown(KEY_Z))                         j |= 0x10;   /* J_A      */
    if (IsKeyDown(KEY_X))                         j |= 0x20;   /* J_B      */
    if (IsKeyDown(KEY_RIGHT_SHIFT) || IsKeyDown(KEY_BACKSPACE)) j |= 0x40;   /* J_SELECT */
    if (IsKeyDown(KEY_ENTER))                     j |= 0x80;   /* J_START  */
    return j;
}

int plat_should_quit(void)
{
    return WindowShouldClose();
}

void plat_shutdown(void)
{
    if (IsWindowReady()) {
        UnloadTexture(tex);
        CloseWindow();
    }
}
