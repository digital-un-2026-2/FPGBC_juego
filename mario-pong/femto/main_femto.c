#include "game.h"
#include "hal.h"

int main(void)
{
    hal_init();
    game_init();

    while (1)
    {
        game_update();
        hal_frame();
    }

    return 0;
}
