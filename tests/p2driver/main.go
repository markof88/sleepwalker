// p2driver: P2 load driver for Substrate v1.1.0 (lab only, not upstream). One gRPC connection via the same
// internal/ateclient that kubectl-ate uses, so no process per call (P5: 100 CLI processes cost ~10 s).
// Output: same CSV as tests/p4/driver.py: phase,name,start_unix,end_unix,seconds,attempts,rc,error
//
// usage: p2driver -phase create|prep|wake|suspend|delete -atespace p2 -template p3g -first 0 -last 9999
//        -conc 1000 [-retry 120s] [-width 7] [-endpoint api.ate-system.svc:443] [-token /var/run/ate/token]
package main

import (
	"bufio"
	"context"
	"flag"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"

	ateapi "go.ate.dev/substrate/api/ateapi/v1"
	"go.ate.dev/substrate/internal/ateclient"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func main() {
	phase := flag.String("phase", "", "create|prep|wake|suspend|delete")
	space := flag.String("atespace", "p2", "atespace")
	tmpl := flag.String("template", "p3g", "actor template (also the name prefix)")
	first := flag.Int("first", 0, "first index")
	last := flag.Int("last", -1, "last index (inclusive)")
	conc := flag.Int("conc", 100, "parallel calls")
	width := flag.Int("width", 7, "digits in the actor name")
	retry := flag.Duration("retry", 0, "retry ResourceExhausted/Unavailable/Aborted up to this long per step")
	endpoint := flag.String("endpoint", "api.ate-system.svc:443", "ate-api-server")
	token := flag.String("token", "/var/run/ate/token", "bearer token file")
	timeout := flag.Duration("timeout", 10*time.Minute, "per call timeout")
	flag.Parse()

	ctx := context.Background()
	cli, err := ateclient.NewClient(ctx, "", "", *endpoint, *token, false)
	if err != nil {
		fmt.Fprintln(os.Stderr, "connect:", err)
		os.Exit(2)
	}
	defer cli.Close()

	ref := func(n string) *ateapi.ObjectRef { return &ateapi.ObjectRef{Atespace: *space, Name: n} }
	call := map[string][]func(context.Context, string) error{
		"create": {func(c context.Context, n string) error {
			_, err := cli.CreateActor(c, &ateapi.CreateActorRequest{Actor: &ateapi.Actor{
				Metadata:      &ateapi.ResourceMetadata{Atespace: *space, Name: n},
				ActorTemplate: ref(*tmpl)}})
			return err
		}},
		"wake": {func(c context.Context, n string) error {
			_, err := cli.ResumeActor(c, &ateapi.ResumeActorRequest{Actor: ref(n)})
			return err
		}},
		"suspend": {func(c context.Context, n string) error {
			_, err := cli.SuspendActor(c, &ateapi.SuspendActorRequest{Actor: ref(n),
				Options: &ateapi.SuspendOptions{Mode: ateapi.DurabilityMode_DURABILITY_MODE_SYNCHRONOUS}})
			return err
		}},
		"delete": {func(c context.Context, n string) error {
			_, err := cli.DeleteActor(c, &ateapi.DeleteActorRequest{Actor: ref(n)})
			return err
		}},
	}
	call["prep"] = []func(context.Context, string) error{call["wake"][0], call["suspend"][0]}
	steps, ok := call[*phase]
	if !ok || *last < *first {
		fmt.Fprintln(os.Stderr, "bad -phase or -first/-last")
		os.Exit(2)
	}

	out := bufio.NewWriterSize(os.Stdout, 1<<20)
	var mu sync.Mutex
	emit := func(s string) { mu.Lock(); out.WriteString(s); mu.Unlock() }
	emit(fmt.Sprintf("# %s %s/%s %d-%d concurrency=%d retry=%s start=%.3f\n", *phase, *space, *tmpl, *first, *last, *conc, *retry, now()))

	jobs := make(chan int, *conc*2)
	var wg sync.WaitGroup
	for w := 0; w < *conc; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range jobs {
				name := fmt.Sprintf("%s-%0*d", *tmpl, *width, i)
				t0 := now(); attempts := 0; rc := 0; msg := ""
				for _, step := range steps {
					for {
						attempts++
						c, cancel := context.WithTimeout(ctx, *timeout)
						err := step(c, name)
						cancel()
						if err == nil {
							rc, msg = 0, ""
							break
						}
						st, _ := status.FromError(err)
						rc, msg = int(st.Code()), st.Message()
						retryable := st.Code() == codes.ResourceExhausted || st.Code() == codes.Unavailable || st.Code() == codes.Aborted
						if !retryable || *retry <= 0 || now()-t0 > retry.Seconds() {
							break
						}
						time.Sleep(2 * time.Second)
					}
					if rc != 0 {
						break
					}
				}
				t1 := now()
				msg = strings.ReplaceAll(strings.Join(strings.Fields(msg), " "), ",", ";")
				if len(msg) > 160 {
					msg = msg[:160]
				}
				emit(fmt.Sprintf("%s,%s,%.3f,%.3f,%.3f,%d,%d,%s\n", *phase, name, t0, t1, t1-t0, attempts, rc, msg))
			}
		}()
	}
	go func() { // flush every 2 s so kubectl logs shows progress
		for range time.Tick(2 * time.Second) {
			mu.Lock(); out.Flush(); mu.Unlock()
		}
	}()
	for i := *first; i <= *last; i++ {
		jobs <- i
	}
	close(jobs)
	wg.Wait()
	emit(fmt.Sprintf("# end=%.3f\n", now()))
	mu.Lock(); out.Flush(); mu.Unlock()
}

func now() float64 { return float64(time.Now().UnixNano()) / 1e9 }
