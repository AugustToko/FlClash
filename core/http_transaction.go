package core

import (
	"fmt"
	"net"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/metacubex/mihomo/component/observer"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const (
	defaultHTTPTransactionMaxEntries       = 500
	minimumHTTPTransactionMaxEntries       = 25
	maximumHTTPTransactionMaxEntries       = 2000
	defaultHTTPTransactionRetentionSeconds = 15 * 60
	minimumHTTPTransactionRetentionSeconds = 60
	maximumHTTPTransactionRetentionSeconds = 60 * 60
	maximumHTTPTransactionSessionIDBytes   = 128
)

type HTTPTransactionCaptureParams struct {
	Enabled          bool   `json:"enabled"`
	SessionID        string `json:"sessionId"`
	MaxEntries       int    `json:"maxEntries"`
	RetentionSeconds int    `json:"retentionSeconds"`
}

type HTTPTransactionCaptureStatus struct {
	Enabled          bool   `json:"enabled"`
	SessionID        string `json:"sessionId"`
	Mode             string `json:"mode"`
	MaxEntries       int    `json:"maxEntries"`
	RetentionSeconds int    `json:"retentionSeconds"`
	EntryCount       int    `json:"entryCount"`
	Revision         uint64 `json:"revision"`
	Evicted          uint64 `json:"evicted"`
}

type HTTPTransactionSnapshot struct {
	Status       HTTPTransactionCaptureStatus `json:"status"`
	Transactions []*HTTPTransaction           `json:"transactions"`
}

type HTTPTransactionRequest struct {
	Method               string   `json:"method"`
	Path                 string   `json:"path"`
	Version              string   `json:"version"`
	HeaderNames          []string `json:"headerNames"`
	HeadersComplete      bool     `json:"headersComplete"`
	PathTruncated        bool     `json:"pathTruncated"`
	AuthorityTruncated   bool     `json:"authorityTruncated"`
	HeaderNamesTruncated bool     `json:"headerNamesTruncated"`
}

type HTTPTransactionResponse struct {
	Version                           string   `json:"version"`
	StatusCode                        int      `json:"statusCode"`
	InformationalStatusCodes          []int    `json:"informationalStatusCodes"`
	HeaderNames                       []string `json:"headerNames"`
	HeadersComplete                   bool     `json:"headersComplete"`
	ObservedBytes                     int      `json:"observedBytes"`
	Truncated                         bool     `json:"truncated"`
	HeaderNamesTruncated              bool     `json:"headerNamesTruncated"`
	InformationalStatusCodesTruncated bool     `json:"informationalStatusCodesTruncated"`
}

type HTTPTransactionTLS struct {
	ServerName                 string   `json:"serverName"`
	ALPN                       []string `json:"alpn"`
	LegacyVersion              string   `json:"legacyVersion"`
	SupportedVersions          []string `json:"supportedVersions"`
	EncryptedClientHello       bool     `json:"encryptedClientHello"`
	ClientHelloComplete        bool     `json:"clientHelloComplete"`
	ALPNTruncated              bool     `json:"alpnTruncated"`
	SupportedVersionsTruncated bool     `json:"supportedVersionsTruncated"`
}

type HTTPTransactionTimings struct {
	RequestHeadersMilliseconds  int64 `json:"requestHeadersMilliseconds"`
	ResponseHeadersMilliseconds int64 `json:"responseHeadersMilliseconds,omitempty"`
	TotalMilliseconds           int64 `json:"totalMilliseconds,omitempty"`
}

type HTTPTransactionPrivacy struct {
	QueryCaptured        bool `json:"queryCaptured"`
	HeaderValuesCaptured bool `json:"headerValuesCaptured"`
	CookieValuesCaptured bool `json:"cookieValuesCaptured"`
	RequestBodyCaptured  bool `json:"requestBodyCaptured"`
	ResponseBodyCaptured bool `json:"responseBodyCaptured"`
	CertificateCaptured  bool `json:"certificateCaptured"`
	DecryptedTLSCaptured bool `json:"decryptedTlsCaptured"`
}

type HTTPTransaction struct {
	ID                string                   `json:"id"`
	ConnectionID      string                   `json:"connectionId"`
	SessionID         string                   `json:"sessionId"`
	Revision          uint64                   `json:"revision"`
	StartedAt         time.Time                `json:"startedAt"`
	ObservedAt        time.Time                `json:"observedAt"`
	UpdatedAt         time.Time                `json:"updatedAt"`
	Kind              string                   `json:"kind"`
	Transport         string                   `json:"transport"`
	InboundType       string                   `json:"inboundType"`
	Scheme            string                   `json:"scheme"`
	Authority         string                   `json:"authority"`
	Host              string                   `json:"host"`
	DestinationIP     string                   `json:"destinationIP"`
	DestinationPort   uint16                   `json:"destinationPort"`
	SourceIP          string                   `json:"sourceIP"`
	SourcePort        uint16                   `json:"sourcePort"`
	Process           string                   `json:"process"`
	ProcessPath       string                   `json:"processPath"`
	UID               uint32                   `json:"uid"`
	Rule              string                   `json:"rule"`
	RulePayload       string                   `json:"rulePayload"`
	Chains            []string                 `json:"chains"`
	ProviderChains    []string                 `json:"providerChains"`
	Upload            int64                    `json:"upload"`
	Download          int64                    `json:"download"`
	RemoteDestination string                   `json:"remoteDestination"`
	ObservedBytes     int                      `json:"observedBytes"`
	Truncated         bool                     `json:"truncated"`
	Complete          bool                     `json:"complete"`
	Request           *HTTPTransactionRequest  `json:"request,omitempty"`
	Response          *HTTPTransactionResponse `json:"response,omitempty"`
	TLS               *HTTPTransactionTLS      `json:"tls,omitempty"`
	Timings           HTTPTransactionTimings   `json:"timings"`
	Privacy           HTTPTransactionPrivacy   `json:"privacy"`
}

type httpTransactionStore struct {
	mu         sync.Mutex
	enabled    bool
	sessionID  string
	maxEntries int
	retention  time.Duration
	entries    map[string]*HTTPTransaction
	order      []string
	revision   uint64
	evicted    uint64
}

func newHTTPTransactionStore() *httpTransactionStore {
	return &httpTransactionStore{
		maxEntries: defaultHTTPTransactionMaxEntries,
		retention:  defaultHTTPTransactionRetentionSeconds * time.Second,
		entries:    make(map[string]*HTTPTransaction),
	}
}

var currentHTTPTransactions = newHTTPTransactionStore()

func normalizeHTTPTransactionCaptureParams(params HTTPTransactionCaptureParams) (HTTPTransactionCaptureParams, error) {
	params.SessionID = strings.TrimSpace(params.SessionID)
	if params.MaxEntries == 0 {
		params.MaxEntries = defaultHTTPTransactionMaxEntries
	}
	if params.RetentionSeconds == 0 {
		params.RetentionSeconds = defaultHTTPTransactionRetentionSeconds
	}
	if params.MaxEntries < minimumHTTPTransactionMaxEntries || params.MaxEntries > maximumHTTPTransactionMaxEntries {
		return params, &MethodError{
			Code:    "invalid_capture_limit",
			Message: fmt.Sprintf("maxEntries must be between %d and %d", minimumHTTPTransactionMaxEntries, maximumHTTPTransactionMaxEntries),
		}
	}
	if params.RetentionSeconds < minimumHTTPTransactionRetentionSeconds || params.RetentionSeconds > maximumHTTPTransactionRetentionSeconds {
		return params, &MethodError{
			Code:    "invalid_capture_retention",
			Message: fmt.Sprintf("retentionSeconds must be between %d and %d", minimumHTTPTransactionRetentionSeconds, maximumHTTPTransactionRetentionSeconds),
		}
	}
	if !params.Enabled {
		params.SessionID = ""
		return params, nil
	}
	if params.SessionID == "" || len(params.SessionID) > maximumHTTPTransactionSessionIDBytes || strings.IndexFunc(params.SessionID, unicode.IsControl) >= 0 {
		return params, &MethodError{
			Code:    "invalid_capture_session",
			Message: "enabled metadata capture requires a bounded printable sessionId",
		}
	}
	return params, nil
}

func (store *httpTransactionStore) configure(params HTTPTransactionCaptureParams, now time.Time) (HTTPTransactionCaptureStatus, error) {
	normalized, err := normalizeHTTPTransactionCaptureParams(params)
	if err != nil {
		return HTTPTransactionCaptureStatus{}, err
	}

	store.mu.Lock()
	changedSession := normalized.Enabled && store.sessionID != normalized.SessionID
	changed := store.enabled != normalized.Enabled ||
		changedSession ||
		store.maxEntries != normalized.MaxEntries ||
		store.retention != time.Duration(normalized.RetentionSeconds)*time.Second
	store.enabled = normalized.Enabled
	if normalized.Enabled {
		store.sessionID = normalized.SessionID
	}
	store.maxEntries = normalized.MaxEntries
	store.retention = time.Duration(normalized.RetentionSeconds) * time.Second
	if changedSession && normalized.Enabled {
		store.entries = make(map[string]*HTTPTransaction)
		store.order = nil
		store.evicted = 0
	}
	store.pruneLocked(now)
	if changed {
		store.revision++
	}
	status := store.statusLocked()
	store.mu.Unlock()

	observer.Configure(normalized.Enabled, normalized.SessionID)
	return status, nil
}

func (store *httpTransactionStore) disable() HTTPTransactionCaptureStatus {
	store.mu.Lock()
	if store.enabled {
		store.enabled = false
		store.revision++
	}
	status := store.statusLocked()
	store.mu.Unlock()
	observer.Configure(false, "")
	return status
}

func (store *httpTransactionStore) clear() HTTPTransactionCaptureStatus {
	store.mu.Lock()
	store.entries = make(map[string]*HTTPTransaction)
	store.order = nil
	store.revision++
	status := store.statusLocked()
	store.mu.Unlock()
	return status
}

func (store *httpTransactionStore) snapshot(now time.Time) HTTPTransactionSnapshot {
	store.mu.Lock()
	store.pruneLocked(now)
	transactions := make([]*HTTPTransaction, 0, len(store.order))
	for index := len(store.order) - 1; index >= 0; index-- {
		if entry := store.entries[store.order[index]]; entry != nil {
			transactions = append(transactions, cloneHTTPTransaction(entry))
		}
	}
	status := store.statusLocked()
	store.mu.Unlock()
	return HTTPTransactionSnapshot{Status: status, Transactions: transactions}
}

func (store *httpTransactionStore) ingest(info *statistic.TrackerInfo, now time.Time) *HTTPTransaction {
	if info == nil || info.Observation == nil {
		return nil
	}
	observation := info.Observation
	store.mu.Lock()
	defer store.mu.Unlock()
	if !store.enabled || store.sessionID == "" || observation.SessionID != store.sessionID {
		return nil
	}
	store.pruneLocked(now)
	connectionID := info.UUID.String()
	previous := store.entries[connectionID]
	entry := httpTransactionFromTracker(info, now, previous)
	if entry == nil {
		return nil
	}
	store.revision++
	entry.Revision = store.revision
	if previous != nil {
		for index, id := range store.order {
			if id != connectionID {
				continue
			}
			copy(store.order[index:], store.order[index+1:])
			store.order = store.order[:len(store.order)-1]
			break
		}
	}
	store.order = append(store.order, connectionID)
	store.entries[connectionID] = entry
	store.pruneLocked(now)
	return cloneHTTPTransaction(entry)
}

func (store *httpTransactionStore) pruneLocked(now time.Time) {
	cutoff := now.Add(-store.retention)
	kept := store.order[:0]
	for _, id := range store.order {
		entry := store.entries[id]
		if entry == nil || entry.UpdatedAt.Before(cutoff) {
			delete(store.entries, id)
			store.evicted++
			continue
		}
		kept = append(kept, id)
	}
	store.order = kept
	for len(store.order) > store.maxEntries {
		id := store.order[0]
		store.order = store.order[1:]
		delete(store.entries, id)
		store.evicted++
	}
}

func (store *httpTransactionStore) statusLocked() HTTPTransactionCaptureStatus {
	return HTTPTransactionCaptureStatus{
		Enabled:          store.enabled,
		SessionID:        store.sessionID,
		Mode:             "metadata-only",
		MaxEntries:       store.maxEntries,
		RetentionSeconds: int(store.retention / time.Second),
		EntryCount:       len(store.entries),
		Revision:         store.revision,
		Evicted:          store.evicted,
	}
}

func httpTransactionFromTracker(info *statistic.TrackerInfo, now time.Time, previous *HTTPTransaction) *HTTPTransaction {
	observation := info.Observation
	if observation == nil || (observation.HTTP == nil && observation.TLS == nil) {
		return nil
	}
	metadata := info.Metadata
	entry := &HTTPTransaction{
		ID:             info.UUID.String(),
		ConnectionID:   info.UUID.String(),
		SessionID:      observation.SessionID,
		StartedAt:      info.Start.UTC(),
		ObservedAt:     now.UTC(),
		UpdatedAt:      now.UTC(),
		Kind:           observation.Kind,
		ObservedBytes:  observation.ObservedBytes,
		Truncated:      observation.Truncated,
		Rule:           info.Rule,
		RulePayload:    info.RulePayload,
		Chains:         append([]string(nil), info.Chain...),
		ProviderChains: append([]string(nil), info.ProviderChain...),
		Upload:         info.UploadTotal.Load(),
		Download:       info.DownloadTotal.Load(),
		Privacy:        HTTPTransactionPrivacy{},
	}
	if previous != nil {
		entry.ObservedAt = previous.ObservedAt
		entry.Timings.RequestHeadersMilliseconds = previous.Timings.RequestHeadersMilliseconds
	} else {
		requestDelay := now.Sub(info.Start).Milliseconds()
		if requestDelay < 0 {
			requestDelay = 0
		}
		entry.Timings.RequestHeadersMilliseconds = requestDelay
	}
	if metadata != nil {
		entry.Transport = metadata.NetWork.String()
		entry.InboundType = metadata.Type.String()
		entry.Host = strings.ToLower(strings.TrimSpace(metadata.RuleHost()))
		entry.DestinationIP = metadata.DstIP.String()
		entry.DestinationPort = metadata.DstPort
		entry.SourceIP = metadata.SrcIP.String()
		entry.SourcePort = metadata.SrcPort
		entry.Process = metadata.Process
		entry.ProcessPath = metadata.ProcessPath
		entry.UID = metadata.Uid
		entry.RemoteDestination = metadata.RemoteDst
	}
	if request := observation.HTTP; request != nil {
		entry.Scheme = "http"
		if request.Host != "" {
			entry.Host = strings.ToLower(request.Host)
		}
		entry.Request = &HTTPTransactionRequest{
			Method:               request.Method,
			Path:                 request.Target,
			Version:              request.Version,
			HeaderNames:          append([]string(nil), request.HeaderNames...),
			HeadersComplete:      request.HeadersComplete,
			PathTruncated:        request.TargetTruncated,
			AuthorityTruncated:   request.HostTruncated,
			HeaderNamesTruncated: request.HeaderNamesTruncated,
		}
	}
	if response := observation.HTTPResponse; response != nil {
		entry.Response = &HTTPTransactionResponse{
			Version:                           response.Version,
			StatusCode:                        response.StatusCode,
			InformationalStatusCodes:          append([]int(nil), response.InformationalStatusCodes...),
			HeaderNames:                       append([]string(nil), response.HeaderNames...),
			HeadersComplete:                   response.HeadersComplete,
			ObservedBytes:                     response.ObservedBytes,
			Truncated:                         response.Truncated,
			HeaderNamesTruncated:              response.HeaderNamesTruncated,
			InformationalStatusCodesTruncated: response.InformationalStatusCodesTruncated,
		}
		entry.Complete = true
		entry.Timings.ResponseHeadersMilliseconds = response.ObservedAfterMilliseconds
		entry.Timings.TotalMilliseconds = response.ObservedAfterMilliseconds
	}
	if hello := observation.TLS; hello != nil {
		entry.Scheme = "https"
		if hello.ServerName != "" {
			entry.Host = strings.ToLower(hello.ServerName)
		}
		entry.TLS = &HTTPTransactionTLS{
			ServerName:                 hello.ServerName,
			ALPN:                       append([]string(nil), hello.ALPN...),
			LegacyVersion:              hello.LegacyVersion,
			SupportedVersions:          append([]string(nil), hello.SupportedVersions...),
			EncryptedClientHello:       hello.EncryptedClientHello,
			ClientHelloComplete:        hello.ClientHelloComplete,
			ALPNTruncated:              hello.ALPNTruncated,
			SupportedVersionsTruncated: hello.SupportedVersionsTruncated,
		}
	}
	entry.Authority = formatHTTPTransactionAuthority(entry.Host, entry.DestinationPort, entry.Scheme)
	return entry
}

func formatHTTPTransactionAuthority(host string, port uint16, scheme string) string {
	host = strings.TrimSpace(host)
	if host == "" {
		return ""
	}
	defaultPort := uint16(0)
	switch scheme {
	case "http":
		defaultPort = 80
	case "https":
		defaultPort = 443
	}
	if port == 0 || port == defaultPort {
		return host
	}
	return net.JoinHostPort(host, fmt.Sprintf("%d", port))
}

func cloneHTTPTransaction(value *HTTPTransaction) *HTTPTransaction {
	if value == nil {
		return nil
	}
	copyValue := *value
	copyValue.Chains = append([]string(nil), value.Chains...)
	copyValue.ProviderChains = append([]string(nil), value.ProviderChains...)
	if value.Request != nil {
		request := *value.Request
		request.HeaderNames = append([]string(nil), value.Request.HeaderNames...)
		copyValue.Request = &request
	}
	if value.Response != nil {
		response := *value.Response
		response.InformationalStatusCodes = append([]int(nil), value.Response.InformationalStatusCodes...)
		response.HeaderNames = append([]string(nil), value.Response.HeaderNames...)
		copyValue.Response = &response
	}
	if value.TLS != nil {
		tls := *value.TLS
		tls.ALPN = append([]string(nil), value.TLS.ALPN...)
		tls.SupportedVersions = append([]string(nil), value.TLS.SupportedVersions...)
		copyValue.TLS = &tls
	}
	return &copyValue
}

func observeHTTPTransaction(tracker statistic.Tracker) *HTTPTransaction {
	if tracker == nil {
		return nil
	}
	entry := currentHTTPTransactions.ingest(tracker.Info(), time.Now())
	if entry != nil {
		sendMessage(HTTPTransactionMessage, entry)
	}
	return entry
}

func handleConfigureHTTPTransactionCapture(params HTTPTransactionCaptureParams) (HTTPTransactionCaptureStatus, error) {
	return currentHTTPTransactions.configure(params, time.Now())
}

func handleGetHTTPTransactions() HTTPTransactionSnapshot {
	return currentHTTPTransactions.snapshot(time.Now())
}

func handleClearHTTPTransactions() HTTPTransactionCaptureStatus {
	return currentHTTPTransactions.clear()
}

func disableHTTPTransactionCapture() HTTPTransactionCaptureStatus {
	return currentHTTPTransactions.disable()
}

func init() {
	registerMethod(configureHTTPTransactionCaptureMethod, withFallible(handleConfigureHTTPTransactionCapture))
	registerMethod(getHTTPTransactionsMethod, withoutArguments(handleGetHTTPTransactions))
	registerMethod(clearHTTPTransactionsMethod, withoutArguments(handleClearHTTPTransactions))
}
