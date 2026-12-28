# Fair head-to-head rerun: one index plan for both runtimes. Every timed wake uses agents that slept >= 36 min ago
# (no Substrate local copy) and were never woken in an earlier step. 3 repeats per step, rush 1000 once.
SINGLE=("0 19" "20 39" "40 59")
R200=("100 299" "300 499" "500 699")
R500=("1000 1499" "1500 1999" "2000 2499")
R1000="3000 3999"
PREP=("0 59" "100 599" "600 699" "1000 1499" "1500 1999" "2000 2499" "3000 3499" "3500 3999")  # blocks <= 500
WAIT_MIN=36
