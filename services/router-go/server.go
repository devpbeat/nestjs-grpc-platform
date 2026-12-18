package main

import (
	"context"
	"strings"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	routerv1 "github.com/devpbeat/nestjs-grpc-platform/services/router-go/gen/referrals/router/v1"
)

const defaultTeam = "general"

var teams = map[string]string{
	"breast": "breast-care",
	"cervix": "gynaecology",
	"colon":  "digestive",
	"lung":   "thoracic",
	"rectum": "digestive",
}

type server struct {
	routerv1.UnimplementedRouterServiceServer
}

// RouteReferral stops early when the caller has already given up waiting.
func (server) RouteReferral(ctx context.Context, req *routerv1.RouteReferralRequest) (*routerv1.RouteReferralResponse, error) {
	if err := ctx.Err(); err != nil {
		return nil, status.FromContextError(err).Err()
	}
	site := strings.ToLower(strings.TrimSpace(req.GetPrimarySite()))
	if site == "" {
		return nil, status.Error(codes.InvalidArgument, "primary_site is required")
	}
	team, ok := teams[site]
	if !ok {
		team = defaultTeam
	}
	return &routerv1.RouteReferralResponse{NavigatorTeam: team}, nil
}
