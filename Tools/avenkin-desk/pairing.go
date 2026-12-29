package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"errors"
	"math/big"
	"net"
	"net/netip"
	"net/url"
	"os"
	"sort"
	"time"
)

const (
	defaultPort   = 8791
	codeScheme    = "avenkin-desk"
	codeVersion   = "2"
	maxCodeHosts  = 4
	maxNameRunes  = 40
	certValidDays = 3650
)

// Private ranges the receiver may listen on and answer: the home network, a tailnet, this machine.
var ownRanges = []netip.Prefix{
	netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("100.64.0.0/10"),
}

func isOwnNetwork(a netip.Addr) bool {
	a = a.Unmap()
	if a.IsLoopback() {
		return true
	}
	for _, r := range ownRanges {
		if r.Contains(a) {
			return true
		}
	}
	return false
}

// ownAddresses are this machine's addresses a phone could reach, home network first.
func ownAddresses() []netip.Addr {
	found, _ := net.InterfaceAddrs()
	var out []netip.Addr
	for _, f := range found {
		n, ok := f.(*net.IPNet)
		if !ok {
			continue
		}
		a, ok := netip.AddrFromSlice(n.IP)
		if a = a.Unmap(); ok && a.Is4() && !a.IsLoopback() && isOwnNetwork(a) {
			out = append(out, a)
		}
	}
	sortAddresses(out)
	return out
}

// sortAddresses puts the likeliest home address first; 172.16/12 is mostly containers and
// virtual machines.
func sortAddresses(list []netip.Addr) {
	rank := func(a netip.Addr) int {
		for i, r := range []int{2, 0, 3, 1} {
			if ownRanges[r].Contains(a) {
				return i
			}
		}
		return 9
	}
	sort.SliceStable(list, func(i, j int) bool {
		if ri, rj := rank(list[i]), rank(list[j]); ri != rj {
			return ri < rj
		}
		return list[i].Less(list[j])
	})
}

// Certificate is this machine's own, made on first use. The phone trusts it by fingerprint, so
// nothing depends on the name or on who signed it.
func (s *Store) Certificate() (tls.Certificate, error) {
	data, err := os.ReadFile(s.path("identity.pem"))
	if err == nil {
		return tls.X509KeyPair(data, data)
	}
	if !errors.Is(err, os.ErrNotExist) {
		return tls.Certificate{}, err
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	if err != nil {
		return tls.Certificate{}, err
	}
	now := s.now()
	template := &x509.Certificate{
		SerialNumber: serial,
		Subject:      pkix.Name{CommonName: "Avenkin Desk"},
		NotBefore:    now.Add(-24 * time.Hour),
		NotAfter:     now.AddDate(0, 0, certValidDays),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		DNSNames:     []string{"avenkin-desk.local"},
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return tls.Certificate{}, err
	}
	private, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return tls.Certificate{}, err
	}
	out := append(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
		pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: private})...)
	if err := writePrivate(s.path("identity.pem"), out); err != nil {
		return tls.Certificate{}, err
	}
	return tls.X509KeyPair(out, out)
}

func fingerprint(c tls.Certificate) string {
	sum := sha256.Sum256(c.Certificate[0])
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

// pairingCode is what the phone scans: where this machine is, which certificate it must show,
// and the secret to swap for a key, which works once.
func pairingCode(name string, hosts []string, print, secret string) string {
	if len(hosts) > maxCodeHosts {
		hosts = hosts[:maxCodeHosts]
	}
	if r := []rune(cleanNote(name)); len(r) > maxNameRunes {
		name = string(r[:maxNameRunes])
	} else {
		name = string(r)
	}
	q := url.Values{"v": {codeVersion}, "h": hosts, "f": {print}, "c": {secret}, "n": {name}}
	return codeScheme + "://pair?" + q.Encode()
}
