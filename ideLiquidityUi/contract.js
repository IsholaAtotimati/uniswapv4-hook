// =======================
// HOOK CONFIG
// =======================
export const HOOK_ADDRESS = "0xYourHookAddressHere";

// Minimal ABI for IdleLiquidityHookEnterprise
export const HOOK_ABI = [
    "function rebalance(bytes32 pid,uint256 start,uint256 maxBatch)",
    "function harvest(bytes32 pid,uint8 side) returns (uint256)",
    "function prepareReenterBatch(bytes32 pid,uint256 start,uint256 maxBatch)",
    "function needUpdate(bytes32 pid) view returns (bool)"
];

// =======================
// CONTRACT INSTANCE
// =======================
export let hookContract = null;

// Initialize the hook contract. Use `ethers.Contract` if available,
// otherwise provide a lightweight stub that simulates tx objects.
export function initHookContract(signer) {
    if (typeof window !== 'undefined' && window.ethers && window.ethers.Contract) {
        try {
            hookContract = new window.ethers.Contract(HOOK_ADDRESS, HOOK_ABI, signer);
            console.log("Hook contract initialized with ethers:", HOOK_ADDRESS);
            return;
        } catch (err) {
            console.warn('window.ethers.Contract threw, falling back to stub:', err.message || err);
        }
    }

    // Fallback stub for environments without ethers available.
    hookContract = {
        rebalance: async (poolId, start, maxBatch) => {
            console.log('Stub rebalance called', poolId, start, maxBatch);
            return { hash: '0xstub_rebalance', wait: async () => ({}) };
        },
        harvest: async (poolId, side) => {
            console.log('Stub harvest called', poolId, side);
            return { hash: '0xstub_harvest', wait: async () => ({}) };
        },
        prepareReenterBatch: async (poolId, start, maxBatch) => {
            console.log('Stub reenter called', poolId, start, maxBatch);
            return { hash: '0xstub_reenter', wait: async () => ({}) };
        },
        needUpdate: async (poolId) => {
            console.log('Stub needUpdate called', poolId);
            return false;
        }
    };

    console.log("Hook contract initialized with stub:", HOOK_ADDRESS);
}