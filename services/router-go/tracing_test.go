package main

import (
	"fmt"
	"net"
	"strings"
	"testing"
	"time"

	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/propagation"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
	healthv1 "google.golang.org/grpc/health/grpc_health_v1"
	"google.golang.org/grpc/metadata"

	routerv1 "github.com/devpbeat/nestjs-grpc-platform/services/router-go/gen/referrals/router/v1"
)

func restoreTracing(t *testing.T) {
	provider, propagator := otel.GetTracerProvider(), otel.GetTextMapPropagator()
	t.Cleanup(func() {
		otel.SetTracerProvider(provider)
		otel.SetTextMapPropagator(propagator)
	})
}

func TestSpansContinueTheTraceOfTheCallerWithoutReportData(t *testing.T) {
	restoreTracing(t)
	recorder := tracetest.NewSpanRecorder()
	otel.SetTracerProvider(sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(recorder)))
	otel.SetTextMapPropagator(propagation.TraceContext{})
	conn := connect(t)

	const traceID = "0af7651916cd43dd8448eb211c80319c"
	ctx := metadata.AppendToOutgoingContext(t.Context(), "traceparent", "00-"+traceID+"-b7ad6b7169203331-01")
	if _, err := healthv1.NewHealthClient(conn).Check(ctx, &healthv1.HealthCheckRequest{}); err != nil {
		t.Fatal(err)
	}
	client := routerv1.NewRouterServiceClient(conn)
	for _, site := range []string{"Secret-Site", " "} {
		_, _ = client.RouteReferral(ctx, &routerv1.RouteReferralRequest{PrimarySite: site})
	}

	// The server ends a span just after it has sent the reply.
	for deadline := time.Now().Add(5 * time.Second); len(recorder.Ended()) < 2 && time.Now().Before(deadline); {
		time.Sleep(5 * time.Millisecond)
	}
	spans := recorder.Ended()
	if len(spans) != 2 {
		t.Fatalf("got %d spans, want one per routed report and none for health checks", len(spans))
	}
	for _, span := range spans {
		if got := span.SpanContext().TraceID().String(); got != traceID {
			t.Errorf("trace ID = %s, want %s", got, traceID)
		}
		text := fmt.Sprint(span.Name(), span.Attributes(), span.Events(), span.Status())
		if strings.Contains(strings.ToLower(text), "secret-site") {
			t.Errorf("the span holds report data: %s", text)
		}
	}
}

func TestShutdownIsQuickWhenTheTracingBackendHangs(t *testing.T) {
	restoreTracing(t)
	// Accepts connections but never answers.
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	t.Setenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://"+listener.Addr().String())
	stop, err := startTracing(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	client := routerv1.NewRouterServiceClient(connect(t))

	started := time.Now()
	if _, err := client.RouteReferral(t.Context(), &routerv1.RouteReferralRequest{PrimarySite: "lung"}); err != nil {
		t.Fatal(err)
	}
	if took := time.Since(started); took > time.Second {
		t.Errorf("the call took %v", took)
	}
	started = time.Now()
	stop()
	if took := time.Since(started); took > 4*time.Second {
		t.Errorf("the shutdown took %v", took)
	}
}
