"""
NDAGOTECH SparseRoutedGraph (SRG) Engine
Real implementation — DAG-based sparse AI agent execution.
(c) 2026 NDAGOTECH, Inc. — Proprietary Trade Secret TS-001
"""

import time
import hashlib
import json
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Callable, Dict, List, Optional, Tuple


# ── Routing Strategies ────────────────────────────────────────────────────────

class RoutingStrategy(Enum):
    TOP_K     = "top_k"      # Activate K highest-scoring nodes
    THRESHOLD = "threshold"  # Activate all nodes above score threshold
    ADAPTIVE  = "adaptive"   # Dynamic K based on input complexity
    GREEDY    = "greedy"     # Always activate single best node


# ── Node Types ────────────────────────────────────────────────────────────────

class NodeType(Enum):
    INPUT_ROUTER  = "input_router"
    MEMORY_RECALL = "memory_recall"
    INFERENCE     = "inference"
    TOOL_EXECUTOR = "tool_executor"
    SYNTHESIZER   = "synthesizer"
    OUTPUT        = "output"


# ── Core Data Structures ──────────────────────────────────────────────────────

@dataclass
class SRGNode:
    id:           str
    node_type:    NodeType
    label:        str
    weight:       float = 1.0          # Routing priority weight
    dependencies: List[str] = field(default_factory=list)  # predecessor node IDs
    handler:      Optional[Callable] = None  # callable that processes this node
    metadata:     Dict[str, Any] = field(default_factory=dict)

    # Runtime stats (filled during execution)
    last_latency_us: int = 0
    activation_count: int = 0
    score: float = 0.0


@dataclass
class ExecutionTrace:
    """Full record of one graph execution — deterministic and replayable."""
    graph_id:      str
    input_hash:    str
    strategy:      str
    activated:     List[str]           # node IDs in activation order
    pruned:        List[str]           # node IDs that were NOT activated
    node_latencies: Dict[str, int]     # node_id -> microseconds
    total_latency_us: int
    output:        Any
    timestamp:     float = field(default_factory=time.time)

    def to_dict(self) -> dict:
        return {
            "graph_id":        self.graph_id,
            "input_hash":      self.input_hash,
            "strategy":        self.strategy,
            "activated_nodes": self.activated,
            "pruned_nodes":    self.pruned,
            "node_latencies":  self.node_latencies,
            "total_latency_us":self.total_latency_us,
            "reduction_pct":   round(len(self.pruned) / max(len(self.activated) + len(self.pruned), 1) * 100, 1),
            "timestamp":       self.timestamp,
        }


# ── SparseRoutedGraph ─────────────────────────────────────────────────────────

class SparseRoutedGraph:
    """
    Directed Acyclic Graph execution engine for AI agent orchestration.
    Routes inference through a sparse subset of computational nodes.
    """

    def __init__(
        self,
        graph_id:         str,
        strategy:         RoutingStrategy = RoutingStrategy.TOP_K,
        top_k:            int   = 2,
        threshold:        float = 0.7,
        adaptive_min_k:   int   = 1,
        adaptive_max_k:   int   = 4,
    ):
        self.graph_id       = graph_id
        self.strategy       = strategy
        self.top_k          = top_k
        self.threshold      = threshold
        self.adaptive_min_k = adaptive_min_k
        self.adaptive_max_k = adaptive_max_k

        self._nodes: Dict[str, SRGNode] = {}
        self._edges: Dict[str, List[str]] = {}   # node_id -> [successor_ids]
        self._roots: List[str] = []              # nodes with no dependencies
        self._traces: List[ExecutionTrace] = []

    # ── Graph Construction ────────────────────────────────────────────────────

    def add_node(self, node: SRGNode) -> "SparseRoutedGraph":
        self._nodes[node.id] = node
        if node.id not in self._edges:
            self._edges[node.id] = []
        if not node.dependencies:
            if node.id not in self._roots:
                self._roots.append(node.id)
        return self

    def add_edge(self, from_id: str, to_id: str) -> "SparseRoutedGraph":
        """Add directed edge from_id → to_id."""
        if from_id not in self._edges:
            self._edges[from_id] = []
        if to_id not in self._edges[from_id]:
            self._edges[from_id].append(to_id)
        # Ensure to_id is not treated as a root
        if to_id in self._roots:
            self._roots.remove(to_id)
        return self

    # ── Scoring ───────────────────────────────────────────────────────────────

    def _score_node(self, node: SRGNode, context: Dict[str, Any]) -> float:
        """
        Compute routing score for a candidate node given current context.
        Score = base_weight * complexity_factor * recency_factor
        Range: [0.0, 1.0]
        """
        complexity = context.get("complexity", 0.5)   # 0=simple, 1=complex
        recency    = 1.0 / (1.0 + node.activation_count * 0.01)  # slight decay

        score = node.weight * complexity * recency

        # Node-type bonuses
        bonuses = {
            NodeType.MEMORY_RECALL: 0.15,
            NodeType.INFERENCE:     0.20,
            NodeType.SYNTHESIZER:   0.10,
            NodeType.OUTPUT:        0.25,
            NodeType.INPUT_ROUTER:  0.30,
            NodeType.TOOL_EXECUTOR: 0.05,
        }
        score += bonuses.get(node.node_type, 0.0)
        return min(score, 1.0)

    def _estimate_complexity(self, prompt: str) -> float:
        """
        Estimate input complexity from token entropy proxy.
        Simple heuristic: unique word ratio + length factor.
        """
        words  = prompt.lower().split()
        if not words:
            return 0.1
        unique = len(set(words))
        ratio  = unique / len(words)
        length = min(len(words) / 200, 1.0)   # normalize to 200 words
        return round((ratio * 0.6 + length * 0.4), 3)

    # ── Routing Strategies ────────────────────────────────────────────────────

    def _select_nodes(
        self, candidates: List[SRGNode], context: Dict[str, Any]
    ) -> Tuple[List[SRGNode], List[SRGNode]]:
        """
        Returns (activated, pruned) based on current routing strategy.
        """
        scored = sorted(
            [(n, self._score_node(n, context)) for n in candidates],
            key=lambda x: x[1], reverse=True
        )

        if self.strategy == RoutingStrategy.GREEDY:
            activated = [scored[0][0]] if scored else []

        elif self.strategy == RoutingStrategy.TOP_K:
            k = min(self.top_k, len(scored))
            activated = [n for n, _ in scored[:k]]

        elif self.strategy == RoutingStrategy.THRESHOLD:
            activated = [n for n, s in scored if s >= self.threshold]
            if not activated and scored:   # always activate at least one
                activated = [scored[0][0]]

        elif self.strategy == RoutingStrategy.ADAPTIVE:
            complexity = context.get("complexity", 0.5)
            k = self.adaptive_min_k + round(
                complexity * (self.adaptive_max_k - self.adaptive_min_k)
            )
            k = max(self.adaptive_min_k, min(k, len(scored)))
            activated = [n for n, _ in scored[:k]]

        else:
            activated = [n for n, _ in scored]

        # Store scores back on nodes for observability
        score_map = {n.id: s for n, s in scored}
        for node in candidates:
            node.score = score_map.get(node.id, 0.0)

        activated_ids = {n.id for n in activated}
        pruned = [n for n in candidates if n.id not in activated_ids]
        return activated, pruned

    # ── Execution ─────────────────────────────────────────────────────────────

    def execute(self, prompt: str, context: Dict[str, Any] = None) -> ExecutionTrace:
        """
        Execute the graph for a given input prompt.
        Deterministic: same prompt + same config = same execution path.
        """
        if context is None:
            context = {}

        # Compute deterministic input hash
        input_hash = hashlib.sha256(
            f"{prompt}:{self.strategy.value}:{self.top_k}:{self.threshold}".encode()
        ).hexdigest()[:16]

        context["complexity"] = self._estimate_complexity(prompt)
        context["prompt"]     = prompt

        activated_ids: List[str] = []
        pruned_ids:    List[str] = []
        node_latencies: Dict[str, int] = {}
        output = None

        graph_start = time.perf_counter_ns()

        # Topological BFS execution
        visited:  set = set()
        queue:    List[str] = list(self._roots)
        results:  Dict[str, Any] = {}  # node outputs

        while queue:
            batch = []
            next_queue = []

            # Collect all nodes whose dependencies are satisfied
            for node_id in queue:
                if node_id in visited:
                    continue
                node = self._nodes.get(node_id)
                if not node:
                    continue
                deps_met = all(d in visited for d in node.dependencies)
                if deps_met:
                    batch.append(node)
                else:
                    next_queue.append(node_id)

            if not batch:
                break

            # Route: select which nodes in this batch to activate
            active, pruned = self._select_nodes(batch, context)
            pruned_ids.extend(n.id for n in pruned)

            for node in active:
                t0 = time.perf_counter_ns()

                # Gather inputs from predecessor results
                inputs = {dep: results.get(dep) for dep in node.dependencies}

                # Execute node handler if present
                if node.handler:
                    try:
                        node_out = node.handler(prompt, inputs, context)
                    except Exception as e:
                        node_out = {"error": str(e)}
                else:
                    # Default passthrough
                    node_out = {"node": node.id, "type": node.node_type.value}

                results[node.id] = node_out
                output = node_out  # last activated node output is final output

                t1 = time.perf_counter_ns()
                latency_us = (t1 - t0) // 1000

                node.last_latency_us = latency_us
                node.activation_count += 1
                node_latencies[node.id] = latency_us
                activated_ids.append(node.id)
                visited.add(node.id)

            # Enqueue successors
            for node in active:
                for succ_id in self._edges.get(node.id, []):
                    if succ_id not in visited:
                        next_queue.append(succ_id)

            queue = list(dict.fromkeys(next_queue))  # deduplicate, preserve order

        graph_end = time.perf_counter_ns()
        total_us = (graph_end - graph_start) // 1000

        trace = ExecutionTrace(
            graph_id       = self.graph_id,
            input_hash     = input_hash,
            strategy       = self.strategy.value,
            activated      = activated_ids,
            pruned         = pruned_ids,
            node_latencies = node_latencies,
            total_latency_us = total_us,
            output         = output,
        )
        self._traces.append(trace)
        return trace

    # ── Observability ─────────────────────────────────────────────────────────

    def stats(self) -> dict:
        total_nodes = len(self._nodes)
        total_traces = len(self._traces)
        if total_traces == 0:
            avg_reduction = 0.0
            avg_latency_us = 0
        else:
            reductions = [
                len(t.pruned) / max(len(t.activated) + len(t.pruned), 1)
                for t in self._traces
            ]
            avg_reduction = round(sum(reductions) / len(reductions) * 100, 1)
            avg_latency_us = int(
                sum(t.total_latency_us for t in self._traces) / total_traces
            )
        return {
            "graph_id":           self.graph_id,
            "strategy":           self.strategy.value,
            "total_nodes":        total_nodes,
            "total_executions":   total_traces,
            "avg_param_reduction_pct": avg_reduction,
            "avg_latency_us":     avg_latency_us,
            "node_activations":   {
                nid: n.activation_count for nid, n in self._nodes.items()
            },
        }

    def last_trace(self) -> Optional[dict]:
        if self._traces:
            return self._traces[-1].to_dict()
        return None


# ── Default Agent Graph Factory ───────────────────────────────────────────────

def build_default_agent_graph(strategy: RoutingStrategy = RoutingStrategy.TOP_K) -> SparseRoutedGraph:
    """12-node v2 graph. 4 parallel at L1, 3 at L2, 3 at L3. TOP_K=2 → 33.3% reduction."""
    graph = SparseRoutedGraph(graph_id="ndago-default-agent-v2", strategy=strategy, top_k=2, threshold=0.65)
    nodes = [
        SRGNode("input_router",         NodeType.INPUT_ROUTER,  "Input Router",              weight=0.95, dependencies=[]),
        SRGNode("context_classifier",   NodeType.INPUT_ROUTER,  "Context Classifier",        weight=0.88, dependencies=["input_router"]),
        SRGNode("memory_recall",        NodeType.MEMORY_RECALL, "Memory Recall",             weight=0.82, dependencies=["input_router"]),
        SRGNode("threat_assessor",      NodeType.TOOL_EXECUTOR, "Threat Assessor",           weight=0.72, dependencies=["input_router"]),
        SRGNode("query_decomposer",     NodeType.SYNTHESIZER,   "Query Decomposer",          weight=0.65, dependencies=["input_router"]),
        SRGNode("base_inference",       NodeType.INFERENCE,     "Base Model Inference",      weight=0.90, dependencies=["context_classifier","memory_recall"]),
        SRGNode("chain_of_thought",     NodeType.INFERENCE,     "Chain-of-Thought Reasoner", weight=0.80, dependencies=["context_classifier","memory_recall"]),
        SRGNode("structured_extractor", NodeType.SYNTHESIZER,   "Structured Extractor",      weight=0.70, dependencies=["context_classifier","memory_recall"]),
        SRGNode("fact_validator",       NodeType.INFERENCE,     "Fact Validator",            weight=0.78, dependencies=["base_inference"]),
        SRGNode("synthesizer",          NodeType.SYNTHESIZER,   "Synthesis Layer",           weight=0.85, dependencies=["base_inference"]),
        SRGNode("tool_executor",        NodeType.TOOL_EXECUTOR, "Tool Executor",             weight=0.60, dependencies=["base_inference"]),
        SRGNode("output_formatter",     NodeType.OUTPUT,        "Output Formatter",          weight=0.95, dependencies=["synthesizer"]),
    ]
    edges = [
        ("input_router","context_classifier"),("input_router","memory_recall"),
        ("input_router","threat_assessor"),("input_router","query_decomposer"),
        ("context_classifier","base_inference"),("memory_recall","base_inference"),
        ("context_classifier","chain_of_thought"),("memory_recall","chain_of_thought"),
        ("context_classifier","structured_extractor"),("memory_recall","structured_extractor"),
        ("base_inference","fact_validator"),("base_inference","synthesizer"),
        ("base_inference","tool_executor"),("synthesizer","output_formatter"),
    ]
    for n in nodes: graph.add_node(n)
    for s,d in edges: graph.add_edge(s,d)
    return graph
