# p2driver

Load driver for the P2 ladder and the memory sweep. It keeps one gRPC connection to the Substrate API
and runs create, prep, wake, suspend and delete for a range of agents at a set concurrency.
It writes one CSV line per agent: `phase,name,start_unix,end_unix,seconds,attempts,rc,error`.

It imports `go.ate.dev/substrate/internal/ateclient`, so it builds only inside the Substrate v1.1.0
source tree (Apache 2.0):

    cp -r tests/p2driver "$SW_SUBSTRATE_SRC/cmd/p2driver"
    cd "$SW_SUBSTRATE_SRC" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o p2driver ./cmd/p2driver

Then put the binary in a small image and push it to `$SW_P2DRIVER_IMAGE`. The test jobs run it inside the cluster.
