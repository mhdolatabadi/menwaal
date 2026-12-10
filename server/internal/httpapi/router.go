package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"time"

	cal "github.com/mhdolatabadi/menwaal/server/internal/calendar"
	"github.com/mhdolatabadi/menwaal/server/internal/store"
)

type healthResponse struct {
	Status string `json:"status"`
}

type Config struct {
	Calendar      *cal.Service
	AllowedOrigin string
	Ping          func(context.Context) error
	Store         userStore
	ProjectStore  projectsStore
	TaskStore     tasksStore
	SectionStore  sectionsStore
	AuthSecret    []byte
	AuthTokenTTL  time.Duration
}

func NewHandler(config Config) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/v1/health", health(config.Ping))
	if config.AuthTokenTTL == 0 {
		config.AuthTokenTTL = 24 * time.Hour
	}
	if config.Store != nil && len(config.AuthSecret) > 0 {
		auth := newAuthHandler(config.Store, config.AuthSecret, config.AuthTokenTTL)
		if refresh, ok := config.Store.(refreshSessionStore); ok {
			auth.refreshStore = refresh
		}
		mux.HandleFunc("POST /api/v1/auth/register", auth.register)
		mux.HandleFunc("POST /api/v1/auth/login", auth.login)
		mux.HandleFunc("POST /api/v1/auth/refresh", auth.refresh)
		mux.HandleFunc("POST /api/v1/auth/renew", auth.renew)
		mux.HandleFunc("POST /api/v1/auth/revoke", auth.revoke)
		mux.HandleFunc("GET /api/v1/me", auth.me)
		calendarRoutes(mux, auth, config.Calendar)
		if data, ok := config.Store.(calendarEventsStore); ok {
			nativeEventRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(calendarFeedsStore); ok {
			calendarFeedRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(searchStore); ok {
			searchRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(commentsStore); ok {
			commentsRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(recurringTasksStore); ok {
			recurringTaskRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(exportStore); ok {
			mux.HandleFunc("GET /api/v1/export", exportHandler(auth, data))
		}
		if data, ok := config.Store.(syncStore); ok {
			mux.HandleFunc("POST /api/v1/sync", syncHandler(auth, data))
		}
		if data, ok := config.Store.(collaborationStore); ok {
			collaborationRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(agileStore); ok {
			agileRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(habitsStore); ok {
			habitRoutes(mux, auth, data)
		}
		if data, ok := config.Store.(loopHabitsStore); ok {
			mux.HandleFunc("POST /api/v1/habits/import/loop", loopHabitsHandler(auth, data))
		}
		if data, ok := config.Store.(timeStore); ok {
			handler := timeHandler(auth, data)
			mux.HandleFunc("GET /api/v1/time", handler)
			mux.HandleFunc("POST /api/v1/time", handler)
			mux.HandleFunc("POST /api/v1/time/{id}/stop", handler)
			mux.HandleFunc("PATCH /api/v1/time/{id}", handler)
			mux.HandleFunc("DELETE /api/v1/time/{id}", handler)
		}
		taskData := config.TaskStore
		if taskData == nil {
			taskData, _ = config.Store.(tasksStore)
		}
		if taskData != nil {
			tasks := &tasksHandler{auth: auth, data: taskData}
			mux.HandleFunc("GET /api/v1/tasks", tasks.handle)
			mux.HandleFunc("POST /api/v1/tasks", tasks.handle)
			mux.HandleFunc("POST /api/v1/sync/tasks", syncTaskCreateHandler(auth, taskData))
			mux.HandleFunc("PATCH /api/v1/tasks/{id}", tasks.handle)
			mux.HandleFunc("DELETE /api/v1/tasks/{id}", tasks.handle)
			mux.HandleFunc("POST /api/v1/tasks/reorder", tasks.handle)
			mux.HandleFunc("POST /api/v1/tasks/reschedule", tasks.handle)
			mux.HandleFunc("POST /api/v1/tasks/{id}/{action}", tasks.handle)
		}
		sectionData := config.SectionStore
		if sectionData == nil {
			sectionData, _ = config.Store.(sectionsStore)
		}
		if sectionData != nil {
			(&sectionsHandler{auth: auth, data: sectionData}).routes(mux)
		}
		if labelData, ok := config.Store.(labelsStore); ok {
			(&labelsHandler{auth: auth, data: labelData}).routes(mux)
		}
		if projectData := projectStoreFor(config); projectData != nil {
			projects := newProjectsHandler(auth, projectData)
			mux.HandleFunc("GET /api/v1/projects", projects.list)
			mux.HandleFunc("POST /api/v1/projects", projects.create)
			mux.HandleFunc("PATCH /api/v1/projects/{id}", projects.update)
			mux.HandleFunc("DELETE /api/v1/projects/{id}", projects.delete)
		}
	}
	mux.HandleFunc("/api/", func(w http.ResponseWriter, _ *http.Request) { writeError(w, http.StatusNotFound, "not_found") })
	return cors(config.AllowedOrigin, mux)
}

func projectStoreFor(config Config) projectsStore {
	if config.ProjectStore != nil {
		return config.ProjectStore
	}
	if storeWithProjects, ok := config.Store.(interface {
		EnsureInboxProject(context.Context, string) (store.Project, error)
		ListProjects(context.Context, string) ([]store.Project, error)
		CreateProject(context.Context, string, store.ProjectInput) (store.Project, error)
		UpdateProject(context.Context, string, string, store.ProjectUpdate) (store.Project, error)
		DeleteProject(context.Context, string, string) error
	}); ok {
		return storeWithProjects
	}
	return nil
}

func cors(allowedOrigin string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Private task, sync and authentication responses must never be cached
		// by browsers or intermediaries. Offline data lives in the app-owned cache.
		if r.URL.Path == "/api/v1" || strings.HasPrefix(r.URL.Path, "/api/v1/") {
			w.Header().Set("Cache-Control", "no-store")
		}
		w.Header().Add("Vary", "Origin")
		if allowedOrigin == "" || r.Header.Get("Origin") != allowedOrigin {
			next.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Access-Control-Allow-Origin", allowedOrigin)
		if r.Method == http.MethodOptions && r.Header.Get("Access-Control-Request-Method") != "" {
			w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PATCH, PUT, DELETE, OPTIONS")
			w.Header().Set("Access-Control-Max-Age", "600")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func health(ping func(context.Context) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if ping != nil {
			if err := ping(r.Context()); err != nil {
				writeError(w, http.StatusServiceUnavailable, "database_unavailable")
				return
			}
		}
		writeJSON(w, http.StatusOK, healthResponse{Status: "ok"})
	}
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

type errorResponse struct {
	Error string `json:"error"`
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, errorResponse{Error: code})
}
