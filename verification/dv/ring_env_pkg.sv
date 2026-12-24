`timescale 1ns/1ps
package ring_env_pkg;
    import uvm_pkg::*;
    import ring_dv_pkg::*;
    import ring_observer_pkg::*;
    `include "uvm_macros.svh"

    class ring_env_config extends ring_config;
        `uvm_object_utils(ring_env_config)
        virtual ring_tap tap;
        bit coverage_enabled = 1;
        bit [10:0] streams = '0;
        function new(string name = "ring_env_config");
            super.new(name);
        endfunction
    endclass

    class ring_subenv extends uvm_env;
        `uvm_component_utils(ring_subenv)
        ring_env_config cfg;
        ring_api api;
        ring_monitor mon;
        ring_scoreboard sb;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(ring_env_config)::get(this, "", "cfg", cfg) ||
                cfg == null || !cfg.valid())
                `uvm_fatal("RB_CONFIG", "Missing or inconsistent ring_env_config")
            api = new(cfg);
            if (cfg.tap != null) begin
                uvm_config_db#(virtual ring_tap)::set(this, "mon", "tap", cfg.tap);
                mon = ring_monitor::type_id::create("mon", this);
                mon.coverage_enabled = cfg.coverage_enabled;
            end
            if (cfg.streams != 0) begin
                sb = ring_scoreboard::type_id::create("sb", this);
                sb.enable = cfg.streams;
            end
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            if (mon != null && sb != null) mon.ap.connect(sb.actual);
        endfunction
    endclass

    `include "ring_reference.svh"
endpackage
