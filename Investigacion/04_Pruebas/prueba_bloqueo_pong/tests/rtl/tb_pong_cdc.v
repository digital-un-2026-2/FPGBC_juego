`timescale 1ns/1ps
// Regression for FPGBC_pantalla 73011ee (static assets interface).
module tb_pong_cdc;
    reg clk_sys=0, clk_byte=0, run_byte=1;
    always #12.5 clk_sys=~clk_sys;
    always #7 if (run_byte) clk_byte=~clk_byte;
    reg rst_sys=1, rst_byte=1;
    reg valid=0, set_sprite=0, write_hud=0, commit=0, frame=0;
    wire sys_ready, pending, byte_ready, byte_valid;
    wire byte_sprite, byte_hud, byte_commit, spr_wr, hud_wr, apply_scene, applied;
    wire [1:0] byte_id, byte_pattern;
    wire signed [7:0] byte_x, byte_y;
    wire [23:0] byte_color;
    wire byte_enable;
    wire [3:0] byte_col;
    wire [7:0] byte_char;
    integer sprites=0, huds=0, frames=0;

    scene_cmd_cdc cdc (
        .CLK_SYS(clk_sys), .RST_SYS(rst_sys), .SYS_CMD_VALID(valid),
        .SYS_SET_SPRITE(set_sprite), .SYS_WRITE_HUD(write_hud), .SYS_COMMIT(commit),
        .SYS_HUD_COL(4'd3), .SYS_HUD_CHAR(8'h41), .SYS_SPR_ID(2'd1),
        .SYS_SPR_X(8'sd42), .SYS_SPR_Y(8'sd65), .SYS_SPR_COLOR(24'h50c8ff),
        .SYS_SPR_PATTERN(2'd0), .SYS_SPR_ENABLE(1'b1),
        .SYS_CMD_READY(sys_ready), .SYS_COMMIT_PENDING(pending),
        .CLK_BYTE(clk_byte), .RST_BYTE(rst_byte), .BYTE_CMD_READY(byte_ready),
        .BYTE_COMMIT_APPLIED(applied), .BYTE_CMD_VALID(byte_valid),
        .BYTE_SET_SPRITE(byte_sprite), .BYTE_WRITE_HUD(byte_hud), .BYTE_COMMIT(byte_commit),
        .BYTE_HUD_COL(byte_col), .BYTE_HUD_CHAR(byte_char), .BYTE_SPR_ID(byte_id),
        .BYTE_SPR_X(byte_x), .BYTE_SPR_Y(byte_y), .BYTE_SPR_COLOR(byte_color),
        .BYTE_SPR_PATTERN(byte_pattern), .BYTE_SPR_ENABLE(byte_enable)
    );
    scene_commit scene (
        .CLK_BYTE(clk_byte), .RST_BYTE(rst_byte), .CMD_VALID(byte_valid),
        .SET_SPRITE(byte_sprite), .WRITE_HUD(byte_hud), .COMMIT(byte_commit),
        .FRAME_ADVANCE(frame), .CMD_READY(byte_ready), .SPR_WR(spr_wr),
        .HUD_WR(hud_wr), .SCENE_APPLY(apply_scene), .COMMIT_APPLIED(applied)
    );

    always @(negedge clk_byte) if (!rst_byte) begin
        if (spr_wr) begin
            if (byte_id !== 2'd1 || byte_x !== 8'sd42 || byte_y !== 8'sd65 ||
                byte_color !== 24'h50c8ff || byte_pattern !== 2'd0 || byte_enable !== 1'b1)
                $fatal(1,"Sprite payload corrupted");
            sprites = sprites + 1;
        end
        if (hud_wr) begin
            if (byte_col !== 4'd3 || byte_char !== 8'h41) $fatal(1,"HUD payload corrupted");
            huds = huds + 1;
        end
        if (apply_scene) frames = frames + 1;
    end

    task send;
        input [2:0] op;
        begin
            @(negedge clk_sys);
            while (sys_ready !== 1'b1) @(negedge clk_sys);
            {set_sprite,write_hud,commit}=op;
            valid=1;
            @(negedge clk_sys);
            valid=0;
            {set_sprite,write_hud,commit}=0;
        end
    endtask
    task wait_ready;
        begin
            while (sys_ready !== 1'b1) @(negedge clk_sys);
        end
    endtask
    task advance_frame;
        begin
            @(posedge clk_byte); frame=1;
            @(posedge clk_byte); frame=0;
        end
    endtask

    initial begin
        $dumpfile("pong_cdc.vcd");
        $dumpvars(0,tb_pong_cdc);
        repeat(8) @(negedge clk_sys);
        rst_sys=0; rst_byte=0;
        send(3'b100); wait_ready();
        send(3'b010); wait_ready();
        if (sprites!=1 || huds!=1) $fatal(1,"Missing sprite/HUD command");
        $display("OK 1: sprite and HUD commands acknowledged, payload intact");

        send(3'b001); wait_ready();
        repeat(10) @(negedge clk_sys);
        if (pending!==1'b1 || byte_ready!==1'b0 || frames!=0)
            $fatal(1,"COMMIT must wait for FRAME_ADVANCE");
        $display("OK 2: COMMIT remains pending without FRAME_ADVANCE");

        send(3'b100);
        repeat(20) @(negedge clk_sys);
        if (sys_ready!==1'b0 || sprites!=1 || pending!==1'b1)
            $fatal(1,"Command must wait behind pending COMMIT");
        $display("OK 3: a new command is held behind pending COMMIT");
        advance_frame(); wait_ready();
        while (pending!==1'b0) @(negedge clk_sys);
        if (frames!=1 || sprites!=2) $fatal(1,"Frame or queued command lost");
        $display("OK 4: FRAME_ADVANCE releases COMMIT and queued command");

        @(posedge clk_byte); #1; run_byte=0;
        send(3'b001);
        repeat(20) @(negedge clk_sys);
        if (sys_ready!==1'b0 || pending!==1'b1 || frames!=1)
            $fatal(1,"Expected missing CDC acknowledgement while byte clock stopped");
        $display("OK 5: stopped byte clock prevents CDC acknowledgement");
        run_byte=1; wait_ready();
        advance_frame();
        while (pending!==1'b0) @(negedge clk_sys);
        if (frames!=2 || sprites!=2 || huds!=1) $fatal(1,"Recovery counts incorrect");
        $display("OK 6: restored byte clock and FRAME_ADVANCE release COMMIT");
        $display("6/6 RTL scenarios passed (ideal clocks, synthetic FRAME_ADVANCE).");
        $finish;
    end
    initial begin
        #100000;
        $fatal(1,"Global simulation timeout");
    end
endmodule
