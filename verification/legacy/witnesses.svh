    // These checks require the legacy behavior. A repaired DUT should fail here.
    initial clk = 0;
    always #5 clk = !clk;
    initial begin
        reset_node();
        send(8'h01, 12, 42);
        send(8'h19, 12, 42);
        tick(20);
        if ($bits(bus_in)!=309 || rw!=2 || responses.size()!=2 ||
            responses[0]!==responses[1] || responses[0].opcode[2:0]!=2)
            $fatal(1,"opcode alias changed");
        $display("W1 309-bit model aliases write opcodes 01/19. Original 49-bit mapping unknown");

        saturation();
        $display("W2 XBC 48 -> 6 after 6 long packets -> 0 after 2 short. No refill in 8 blocked cycles");
        $display("W3 while memory stalled 9 register writes offered, 8 committed and overflow raised");

        reset_node();
        bsi_wr_full_word = 3;
        repeat (2) begin
            bsi_wr = 1; tick(); bsi_wr = 0; tick(9);
            bsi_wr_data[63:56] = '1;
            bsi_wr_data[127:120] = '1;
        end
        if (emitted.size()!=14) $fatal(1,"expected 2 complete packets");
        for (int i=0;i<7;i++) begin
            if (emitted[i]!==emitted[i+7]) $fatal(1,"payload difference visible");
        end
        $display("W4 flipping [63:56] and [127:120] changes no output beat if all 184 bits matter");

        reset_node();
        send(1, 12, 42);
        send(1, 13, 43);
        tick(20);
        if (rw!=2 || responses.size()!=2 || responses[0].node_id!=ID ||
            responses[0]!==responses[1]) $fatal(1,"response identity changed");
        $display("W5 two distinct writes yield identical replies addressed to target, no explicit source/tag");

        reset_node();
        send(8'h20, 'h2000);
        while (!bmi_rd) tick();
        send(8'h21, 'h2001, 123);
        send(1, 12, 1);
        dev_ack = 1;
        repeat (64) begin
            send(1, 12, 1);
            tick(3);
        end
        if (rw<63 || mw!=0 || mr!=1 || bsi_excpt) $fatal(1,"VC1 postponement changed");
        $display("W6 queued VC1 write waited 256 cycles behind %0d VC0 writes without overflow",rw);
        tick(20);
        if (mw!=1 || rw!=65 || bsi_excpt) $fatal(1,"VC1 did not recover after VC0 drained");
        $finish;
    end
endmodule
