// Synthetic example for fail-closed-review: checkout health probe.
// Used by the load balancer and the public status page.
package main

import (
	"fmt"
	"net/http"
	"time"
)

const probeURL = "https://app.example.com/static/ping.txt"

func checkoutHealthy(client *http.Client) bool {
	resp, err := client.Get(probeURL)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	return resp.StatusCode == http.StatusOK
}

func main() {
	client := &http.Client{Timeout: 3 * time.Second}
	if checkoutHealthy(client) {
		fmt.Println("checkout=healthy")
		return
	}
	fmt.Println("checkout=unhealthy")
}
