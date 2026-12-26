`timescale 1ns/1ps
package capacity;
  typedef logic [63:0] count_t;
  typedef enum logic [5:0] {KiB = 10, MiB = 20, GiB = 30} unit_t;
  typedef struct packed { count_t id, bytes; } device_t;
  typedef device_t [59:0] list_t;
  typedef enum logic [1:0] {OK, BAD_ID, BAD_SIZE, SMALL_WINDOW} problem_t;
  typedef struct packed {
    logic [63:0][27:0] bytes;
    logic [63:0][3:0] selectors;
    int bad_entry;
    problem_t problem;
  } layout_t;

  function automatic count_t size(input count_t n, input unit_t unit_name);
    if ($isunknown({n, unit_name}) || (unit_name != KiB && unit_name != MiB && unit_name != GiB)) return 0;
    if (n > (64'd8589934592 >> unit_name)) return 0;
    return n << unit_name;
  endfunction

  function automatic device_t dev(input count_t id, n, input unit_t unit_name);
    return {id, size(n, unit_name)};
  endfunction

  function automatic layout_t layout(input count_t window_bytes, input list_t devices,
                                     input int count);
    layout_t result;
    count_t slot, page, id, previous, bytes;
    result = '0;
    if (count > 60) return result;
    slot = window_bytes / 64;
    page = slot / 2;
    previous = 2;
    for (int i = count - 1; i >= 0; i--) begin
      id = devices[i].id;
      bytes = devices[i].bytes;
      if ($isunknown(id) || id <= previous || id > 62)
        result.problem = BAD_ID;
      else if ($isunknown(bytes) || bytes < 16*1024 || bytes > 128*1024*1024 || !$onehot(bytes))
        result.problem = BAD_SIZE;
      else if (bytes > slot && slot < 32*1024)
        result.problem = SMALL_WINDOW;
      if (result.problem != OK) begin
        result.bad_entry = count - i;
        return result;
      end
      previous = id;
      result.bytes[id[5:0]] = bytes[27:0];
      if (bytes > slot)
        result.selectors[id[5:0]] = 4'($unsigned($clog2(bytes / page)));
    end
    return result;
  endfunction
endpackage
