package main

import (
	"context"
	"net"
	"testing"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/credentials/insecure"
	healthv1 "google.golang.org/grpc/health/grpc_health_v1"
	"google.golang.org/grpc/status"
	"google.golang.org/grpc/test/bufconn"

	routerv1 "github.com/devpbeat/nestjs-grpc-platform/services/router-go/gen/referrals/router/v1"
)

// connect runs the real server over an in-memory connection.
func connect(t *testing.T) *grpc.ClientConn {
	t.Helper()
	listener := bufconn.Listen(1 << 20)
	grpcServer, _ := newServer()
	go func() { _ = grpcServer.Serve(listener) }()
	t.Cleanup(grpcServer.Stop)

	conn, err := grpc.NewClient("passthrough:///router",
		grpc.WithContextDialer(func(ctx context.Context, _ string) (net.Conn, error) { return listener.DialContext(ctx) }),
		grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	return conn
}

func TestRouteReferral(t *testing.T) {
	client := routerv1.NewRouterServiceClient(connect(t))
	tests := []struct {
		name, site, team string
		code             codes.Code
	}{
		{"known site", "breast", "breast-care", codes.OK},
		{"case and spaces", "  Lung ", "thoracic", codes.OK},
		{"unknown site", "elbow", "general", codes.OK},
		{"blank site", "  ", "", codes.InvalidArgument},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			reply, err := client.RouteReferral(t.Context(), &routerv1.RouteReferralRequest{PrimarySite: tt.site})
			if status.Code(err) != tt.code {
				t.Fatalf("code = %v, want %v", status.Code(err), tt.code)
			}
			if reply.GetNavigatorTeam() != tt.team {
				t.Fatalf("team = %q, want %q", reply.GetNavigatorTeam(), tt.team)
			}
		})
	}
}

func TestRouteReferralStopsWhenTheDeadlineHasPassed(t *testing.T) {
	ctx, cancel := context.WithDeadline(t.Context(), time.Now().Add(-time.Second))
	defer cancel()
	_, err := server{}.RouteReferral(ctx, &routerv1.RouteReferralRequest{PrimarySite: "breast"})
	if status.Code(err) != codes.DeadlineExceeded {
		t.Fatalf("code = %v, want DeadlineExceeded", status.Code(err))
	}
}

func TestHealth(t *testing.T) {
	reply, err := healthv1.NewHealthClient(connect(t)).Check(t.Context(), &healthv1.HealthCheckRequest{})
	if err != nil || reply.GetStatus() != healthv1.HealthCheckResponse_SERVING {
		t.Fatalf("health = %v, %v", reply.GetStatus(), err)
	}
}
