// SPDX-License-Identifier:Apache-2.0

package openperouter

import (
	"context"
	"fmt"
	"time"

	. "github.com/onsi/ginkgo/v2"
	. "github.com/onsi/gomega"
	"github.com/openperouter/openperouter/api/v1alpha1"
	corev1 "k8s.io/api/core/v1"
	apimeta "k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/labels"
	"sigs.k8s.io/controller-runtime/pkg/client"
)

func GetNodeStatus(cli client.Client, nodeName string) (*v1alpha1.RouterNodeConfigurationStatus, error) {
	status := &v1alpha1.RouterNodeConfigurationStatus{}
	err := cli.Get(context.Background(), client.ObjectKey{
		Name:      nodeName,
		Namespace: Namespace,
	}, status)
	if err != nil {
		return nil, err
	}
	return status, nil
}

// AssertNodesStatusReady verifies Ready=True and Degraded=False for node statuses
// in the selected node set. An empty selector checks all node statuses.
func AssertNodesStatusReady(cli client.Client) {
	GinkgoHelper()
	Eventually(func(g Gomega) {
		statuses := selectedNodeStatuses(g, cli)
		g.Expect(statuses).NotTo(BeEmpty(), "should have at least one node status")

		for _, nodeStatus := range statuses {
			g.Expect(nodeStatus.Status).NotTo(BeNil(),
				fmt.Sprintf("node-status %q should have status set", nodeStatus.Name))
			g.Expect(apimeta.IsStatusConditionPresentAndEqual(nodeStatus.Status.Conditions, v1alpha1.ConditionTypeReady, metav1.ConditionTrue)).
				To(BeTrue(), fmt.Sprintf("node-status %q Ready should be True", nodeStatus.Name))
			g.Expect(apimeta.IsStatusConditionPresentAndEqual(nodeStatus.Status.Conditions, v1alpha1.ConditionTypeDegraded, metav1.ConditionFalse)).
				To(BeTrue(), fmt.Sprintf("node-status %q Degraded should be False", nodeStatus.Name))
			g.Expect(nodeStatus.Status.FailedResources).To(BeEmpty(),
				fmt.Sprintf("node-status %q should have no failed resources", nodeStatus.Name))
		}
	}).WithTimeout(30 * time.Second).WithPolling(2 * time.Second).Should(Succeed())
}

func selectedNodeStatuses(g Gomega, cli client.Client) []v1alpha1.RouterNodeConfigurationStatus {
	if InstrumentedNodesLabel == "" {
		statusList := &v1alpha1.RouterNodeConfigurationStatusList{}
		g.Expect(cli.List(context.Background(), statusList, client.InNamespace(Namespace))).To(Succeed())
		return statusList.Items
	}

	selector, err := labels.Parse(InstrumentedNodesLabel)
	g.Expect(err).NotTo(HaveOccurred())
	nodes := &corev1.NodeList{}
	g.Expect(cli.List(context.Background(), nodes, client.MatchingLabelsSelector{Selector: selector})).To(Succeed())

	statuses := make([]v1alpha1.RouterNodeConfigurationStatus, 0, len(nodes.Items))
	for _, node := range nodes.Items {
		status, err := GetNodeStatus(cli, node.Name)
		g.Expect(err).NotTo(HaveOccurred(), "node %s", node.Name)
		statuses = append(statuses, *status)
	}
	return statuses
}
