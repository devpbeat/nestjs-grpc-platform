// Command router-go serves RouterService over gRPC.
package main

import (
	"context"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"

	"google.golang.org/grpc"
	"google.golang.org/grpc/health"
	healthv1 "google.golang.org/grpc/health/grpc_health_v1"

	routerv1 "github.com/devpbeat/nestjs-grpc-platform/services/router-go/gen/referrals/router/v1"
)

func newServer() (*grpc.Server, *health.Server) {
	grpcServer := grpc.NewServer()
	routerv1.RegisterRouterServiceServer(grpcServer, server{})
	// Standard health service, used by the Kubernetes probes. It starts as SERVING.
	healthServer := health.NewServer()
	healthv1.RegisterHealthServer(grpcServer, healthServer)
	return grpcServer, healthServer
}

func main() {
	address := os.Getenv("ROUTER_ADDRESS")
	if address == "" {
		address = ":50052"
	}
	listener, err := net.Listen("tcp", address)
	if err != nil {
		log.Fatal(err)
	}
	grpcServer, healthServer := newServer()

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	go func() {
		<-ctx.Done()
		// Report unhealthy, then finish open calls before stopping.
		healthServer.Shutdown()
		grpcServer.GracefulStop()
	}()

	log.Printf("router listening on %s", listener.Addr())
	if err := grpcServer.Serve(listener); err != nil {
		log.Fatal(err)
	}
}
