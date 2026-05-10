// Use global `ethers` provided by the local UMD bundle loaded in index.html
import { initHookContract, hookContract } from './contract.js';
const ethers = window.ethers;

// =======================
// MOCK ON-CHAIN DATA
// =======================
const lpData = [
    { lp: '0xLP1', status: 'ACTIVE', liquidity: 1200, yield: 45, score: 88 },
    { lp: '0xLP2', status: 'IDLE', liquidity: 800, yield: 12, score: 62 },
    { lp: '0xLP3', status: 'ACTIVE', liquidity: 2000, yield: 120, score: 95 }
];

// =======================
// METRICS
// =======================
export function updateMetrics() {
    const tvl = lpData.reduce((a, b) => a + b.liquidity, 0);
    const yieldTotal = lpData.reduce((a, b) => a + b.yield, 0);
    const active = lpData.filter(x => x.status === 'ACTIVE').length;

    document.getElementById('tvl').innerText = tvl + ' USDC';
    document.getElementById('idle').innerText = '800 USDC';
    document.getElementById('lps').innerText = active;
    document.getElementById('yield').innerText = yieldTotal + ' USDC';
}

// =======================
// TABLE
// =======================
export function renderTable() {
    const table = document.getElementById('table');
    table.innerHTML = '';

    lpData.forEach(lp => {
        table.innerHTML += `
                <tr>
                        <td>${lp.lp}</td>
                        <td>${lp.status}</td>
                        <td>${lp.liquidity}</td>
                        <td>${lp.yield}</td>
                        <td>${lp.score}</td>
                </tr>
                `;
    });
}

// =======================
// CHART
// =======================
export function drawChart() {
    const canvas = document.getElementById('chart');
    const ctx = canvas.getContext('2d');

    canvas.width = 800;
    canvas.height = 200;

    const data = [1000, 1200, 900, 1400, 1800, 1600];

    ctx.strokeStyle = '#34d399';
    ctx.beginPath();

    data.forEach((v, i) => {
        const x = i * 120;
        const y = 200 - v / 10;

        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
    });

    ctx.stroke();
}

// =======================
// WALLET + CONTRACT
// =======================
let signer;
let provider;
let userAddress;

export async function connectWallet() {
    try {
        if (!window.ethereum) {
            alert('MetaMask not detected');
            return;
        }

        // Prefer ethers BrowserProvider when available (UMD bundle).
        if (typeof window.ethers !== 'undefined' && window.ethers.BrowserProvider) {
            try {
                provider = new window.ethers.BrowserProvider(window.ethereum);
                await provider.send('eth_requestAccounts', []);

                signer = await provider.getSigner();
                userAddress = await signer.getAddress();

                const network = await provider.getNetwork();

                // INIT CONTRACT
                initHookContract(signer);

                console.log('Wallet:', userAddress);
                console.log('Chain:', network.chainId);

                updateWalletUI(userAddress, network.chainId);
                return;
            } catch (err) {
                console.warn('BrowserProvider failed, falling back to direct provider:', err.message || err);
            }
        }

        // Fallback: use EIP-1193 provider directly when ethers is not present.
        provider = window.ethereum;
        const accounts = await provider.request({ method: 'eth_requestAccounts' });
        if (!accounts || accounts.length === 0) throw new Error('No accounts');

        signer = {
            getAddress: async () => accounts[0]
        };
        userAddress = accounts[0];

        const chainIdHex = await provider.request({ method: 'eth_chainId' });
        const network = { chainId: parseInt(chainIdHex, 16) };

        // INIT CONTRACT with the lightweight signer stub
        initHookContract(signer);

        console.log('Wallet (fallback):', userAddress);
        console.log('Chain (fallback):', network.chainId);

        updateWalletUI(userAddress, network.chainId);
    } catch (err) {
        console.error(err);
        alert('Wallet connection failed');
    }
}

// =======================
// WALLET UI
// =======================
export function updateWalletUI(address, chainId) {
    let existing = document.getElementById('walletBadge');

    if (!existing) {
        const badge = document.createElement('div');
        badge.id = 'walletBadge';
        badge.style.cssText = `
                        position: absolute;
                        top: 10px;
                        right: 120px;
                        background: #1f2937;
                        padding: 6px 10px;
                        border-radius: 8px;
                        font-size: 12px;
                        color: #34d399;
                `;
        document.body.appendChild(badge);
        existing = badge;
    }

    existing.innerHTML = `
                ${address.slice(0, 6)}...${address.slice(-4)}
                <br/>
                Chain: ${chainId}
        `;
}

// ======================================================
// 🔥 HOOK CONTRACT ACTIONS (FULL INTEGRATION ADDED)
// ======================================================

// =======================
// REBALANCE
// =======================
export async function rebalance(poolId) {
    try {
        if (!hookContract) return alert('Connect wallet first');

        const tx = await hookContract.rebalance(poolId, 0, 20);

        console.log('Rebalance tx:', tx.hash);
        alert('Rebalance sent');

        await tx.wait();
        alert('Rebalance confirmed');
    } catch (err) {
        console.error(err);
        alert('Rebalance failed');
    }
}

// =======================
// HARVEST
// =======================
export async function harvest(poolId) {
    try {
        if (!hookContract) return alert('Connect wallet first');

        const tx = await hookContract.harvest(poolId, 0);

        console.log('Harvest tx:', tx.hash);
        alert('Harvest sent');

        await tx.wait();
        alert('Yield harvested');
    } catch (err) {
        console.error(err);
        alert('Harvest failed');
    }
}

// =======================
// REENTER BATCH
// =======================
export async function reenter(poolId) {
    try {
        if (!hookContract) return alert('Connect wallet first');

        const tx = await hookContract.prepareReenterBatch(poolId, 0, 20);

        console.log('Reenter tx:', tx.hash);
        alert('Reenter batch sent');

        await tx.wait();
        alert('Reenter complete');
    } catch (err) {
        console.error(err);
    }
}

// =======================
// INIT UI
// =======================
export function initUI() {
    updateMetrics();
    renderTable();
    drawChart();

    // Attach Connect button handler (avoid inline onclick lookup issues)
    const connectBtn = document.getElementById('connectBtn');
    if (connectBtn) connectBtn.addEventListener('click', connectWallet);
}