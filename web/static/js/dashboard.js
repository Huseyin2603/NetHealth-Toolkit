/* ═══════════════════════════════════════════════════
   NetHealth-Toolkit :: Dashboard JS
   ═══════════════════════════════════════════════════ */

let latencyChart = null;

document.addEventListener("DOMContentLoaded", () => {
    initLatencyChart();
    loadLatencyData();
    // Her 5 saniyede grafigi guncelle
    setInterval(loadLatencyData, 5000);
});

function initLatencyChart() {
    const ctx = document.getElementById("latencyChart");
    if (!ctx) return;

    latencyChart = new Chart(ctx, {
        type: "line",
        data: {
            labels: [],
            datasets: [
                {
                    label: "Gecikme (ms)",
                    data: [],
                    borderColor: "#2bcab5",
                    backgroundColor: "rgba(43,202,181,0.1)",
                    fill: true,
                    tension: 0.3,
                    pointRadius: 2,
                    borderWidth: 2
                },
                {
                    label: "Jitter (ms)",
                    data: [],
                    borderColor: "#c8ad63",
                    backgroundColor: "rgba(200,173,99,0.1)",
                    fill: true,
                    tension: 0.3,
                    pointRadius: 2,
                    borderWidth: 2
                }
            ]
        },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            interaction: { intersect: false, mode: "index" },
            plugins: {
                legend: {
                    labels: { color: "#888", font: { size: 12 } }
                }
            },
            scales: {
                x: {
                    ticks: { color: "#666", maxTicksLimit: 15, font: { size: 10 } },
                    grid: { color: "rgba(255,255,255,0.04)" }
                },
                y: {
                    beginAtZero: true,
                    ticks: { color: "#666", font: { size: 11 } },
                    grid: { color: "rgba(255,255,255,0.04)" }
                }
            }
        }
    });
}

function loadLatencyData() {
    fetch("/api/latency?limit=60")
        .then(r => r.json())
        .then(data => {
            if (!latencyChart || data.length === 0) return;

            latencyChart.data.labels = data.map(d => d.time);
            latencyChart.data.datasets[0].data = data.map(d => d.latency_ms);
            latencyChart.data.datasets[1].data = data.map(d => d.jitter_ms);
            latencyChart.update("none");
        })
        .catch(() => {});
}

function updateVendors() {
    const btn = document.getElementById("btnVendor");
    btn.textContent = "Taranıyor...";
    btn.disabled = true;

    fetch("/api/update-vendors", { method: "POST" })
        .then(r => r.json())
        .then(data => {
            btn.textContent = `${data.updated} guncellendi`;
            setTimeout(() => location.reload(), 1500);
        })
        .catch(() => {
            btn.textContent = "Hata!";
            btn.disabled = false;
        });
}
