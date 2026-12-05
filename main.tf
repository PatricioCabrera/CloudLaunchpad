# The platform repo (myownlandingzone) owns this project's CI identity: the GitHub
# OIDC provider and the role CI assumes. Both were adopted there with an import;
# forget them here without deleting them, or CI would lose access mid-apply.
# oidc-self-manage is not adopted, so it is deleted: CI no longer edits its own role.
removed {
  from = module.github_oidc.aws_iam_role.github_actions
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.github_oidc.aws_iam_role_policy_attachment.read_only
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.github_oidc.aws_iam_role_policy.state_lock
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.github_oidc.aws_iam_role_policy.networking_write
  lifecycle {
    destroy = false
  }
}

# The platform repo assigns each project a range and publishes it here. Reading it
# at plan time keeps two projects from ever building overlapping VPCs; if the
# parameter is missing, the plan fails instead of guessing a range.
data "aws_ssm_parameter" "vpc_cidr" {
  name = "/platform/ip-allocations/cloudlaunchpad/cidr"
}

locals {
  # insecure_value, not value: the provider marks value sensitive even for a plain
  # String, which would hide the VPC range in every plan and PR comment.
  vpc_cidr = data.aws_ssm_parameter.vpc_cidr.insecure_value

  # Subnets are carved from whatever range the platform assigned, so a new range
  # moves them with it instead of leaving them outside the VPC.
  subnets = {
    for name, s in var.subnets : name => {
      cidr   = cidrsubnet(local.vpc_cidr, s.newbits, s.netnum)
      public = s.public
    }
  }
}

module "networking" {
  source   = "./modules/networking"
  subnets  = local.subnets
  vpc_cidr = local.vpc_cidr
}

# The budget, Cost Anomaly Detection and their SNS topic cover the whole account,
# so the platform repo owns them now. This drops them from state without deleting
# them. Remove this block once main has applied it.
removed {
  from = module.budget

  lifecycle {
    destroy = false
  }
}

# Resolved at plan time, so the security group follows the operator's current
# address. Lives at root rather than inside the module: a module that phones an
# external service on every plan is not reusable from CI, where the runner's
# public IP means nothing.
data "http" "my_ip" {
  count = var.enable_ec2 ? 1 : 0

  # IPv4-only on purpose. Dual-stack echo services answer over AAAA when the
  # connection prefers IPv6 and report the v6 address, which is useless here:
  # the VPC has no IPv6 CIDR, so the instance is reachable only over IPv4 and
  # the source address AWS sees will be this v4 one. checkip.amazonaws.com
  # publishes no AAAA record, so the answer is always the right family.
  url = "https://checkip.amazonaws.com"
}

module "ec2" {
  count  = var.enable_ec2 ? 1 : 0
  source = "./modules/ec2"

  vpc_id       = module.networking.vpc_id
  subnet_id    = module.networking.subnet_ids["public-a"]
  allowed_cidr = "${chomp(data.http.my_ip[0].response_body)}/32"
}
