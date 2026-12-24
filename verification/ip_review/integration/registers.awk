# Parse only the project's current single-channel RALF subset.
BEGIN { print "constexpr Register regs[] = {" }
/^    register / {
    reg = $2
    offset = substr($3, 2)
    mask = writable = 0
    if (reg in seen) exit 1
    seen[reg] = 1
    n++
}
/^        field / {
    if ($9 != "reset" || $10 != "0;") exit 1
    if ($8 == "rw;") {
        if ($3 != "@0" || writable) exit 1
        writable = 1
        mask = 2 ^ int($6) - 1
    }
}
/^    }/ {
    printf "    {RB_%s, %s, %.0fu, %d},\n", reg, offset, mask, writable
}
/^    block dma_channel=/ {
    if (!blocks++) print "};"
    split($2, a, "=")
    printf "constexpr uint64_t %s = %s\n", a[2], substr($3, 2)
}
END {
    if (blocks != 2 || n != 18) exit 1
}
